import AppKit
import Combine
import Foundation
import FleetBridgeCore
import FleetBridgeMacTransport

typealias DashboardWidget = FleetBridgeCore.Widget

enum SettingsTab: String, CaseIterable, Identifiable {
    case widgets, connections, machines, phone, display, updates
    var id:String { rawValue }
    var title:String { switch self { case .widgets:return "Dashboard";case .connections:return "Connections";case .machines:return "Machines";case .phone:return "iPhone & iPad";case .display:return "Display";case .updates:return "Updates" } }
}

@MainActor final class DashboardStore: ObservableObject {
    @Published var document: DashboardDocument {
        didSet {
            scheduleSave()
            scheduleWidgetPublication()
            machinesDidChange(from:oldValue.remoteHosts)
            weatherLayoutDidChange(from:oldValue)
        }
    }
    @Published var settingsTab=SettingsTab.widgets
    @Published private var reviewedPreviewIDs=Set<String>()
    @Published private var blockedPreviewIDs=Set<String>()
    @Published var selectedID: UUID?
    @Published var feeds: [String: FeedStatus] = [:]
    @Published var refreshing = false
    @Published var serviceSnapshot:FleetBridgeSnapshot?
    @Published var serviceProblem:String?
    @Published var serviceWarning:String?
    let usesService:Bool
    let serviceAccess:(any DashboardServiceAccess)?
    let serviceCacheWrites = DispatchQueue(label: "dev.wokintosh.service-cache", qos: .utility)
    var serviceReady=false
    var serviceNeedsActivation=true
    var pendingMachineEdit:PendingMachineEdit?
    var machineWriteInFlight=false
    var applyingServiceState=false
    var machineSaveTask:Task<Void,Never>?
    @Published var backgroundTaskRoles=BackgroundTaskRoleStore()
    var presentMessage: ((AppMessage) -> Void)?
    private var startupMessage: AppMessage?
    var collectorNotificationReceipts:[String]?
    var queuedCollectorNotifications=Set<String>()
    private var lastSaveError: String?
    @Published private var weatherReadings:[UUID:FleetWeatherReading]=[:]
    @Published private var weatherProblem:String?
    private var submittedWeatherLocations:[FleetWeatherLocation]?
    private var weatherConfigurationTask:Task<Void,Never>?
    private var refreshingWeather=false
    let publisher:WidgetPublisher
    let updates = UpdateController()
    let collectorInstallation = CollectorInstallationController()
    let usage = DashboardUsage()
    let dataDirectory: URL
    private var layoutNeedsBackup=false
    private var saveTask: Task<Void, Never>?
    private var pollTask: Task<Void, Never>?
    private var widgetPublishTask:Task<Void,Never>?
    private let localPython = LocalPythonDiscovery()
    private let actionExecutor:WidgetActionExecutor
    private var actionInFlight=Set<UUID>()
    let agentControlAuthority=AgentControlAuthority()
    var showEditor: (() -> Void)?
    var showSettings: (() -> Void)?
    var presentDashboard: ((UInt32?) -> Void)?

    init(actionExecutor:WidgetActionExecutor?=nil,dataDirectory injectedDirectory:URL?=nil,publisher injectedPublisher:WidgetPublisher?=nil,service injectedService:(any DashboardServiceAccess)?=nil) {
        self.actionExecutor=actionExecutor ?? WidgetActionExecutor()
        let arguments = ProcessInfo.processInfo.arguments
        if let injectedDirectory {
            dataDirectory=injectedDirectory
        } else if let index = arguments.firstIndex(of: "--data-dir"), arguments.indices.contains(index + 1) {
            dataDirectory = URL(fileURLWithPath: arguments[index + 1], isDirectory: true)
        } else {
            dataDirectory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Wokintosh", isDirectory: true)
        }
        usesService=injectedService != nil || injectedDirectory==nil
        serviceAccess=injectedService ?? (usesService ? LiveDashboardService() : nil)
        publisher=injectedPublisher ?? WidgetPublisher(directory:dataDirectory,servesNetwork:!usesService)
        let file = dataDirectory.appendingPathComponent("layout.json")
        var loaded=DashboardDocument.defaultLayout
        var loadNotice:String?
        if FileManager.default.fileExists(atPath:file.path) {
            do { loaded=try JSONDecoder().decode(DashboardDocument.self,from:Data(contentsOf:file)) }
            catch { loadNotice="Saved layout could not be read. Showing defaults; the original will be retained as a backup.";layoutNeedsBackup=true }
        }
        loaded.repairGeometry()
        if arguments.contains("--preview") { loaded.previewMode = true }
        document = loaded
        if let data=try? Data(contentsOf:dataDirectory.appendingPathComponent("background-task-roles.json")),data.count<=1024*1024,
           let roles=try? JSONDecoder().decode(BackgroundTaskRoleStore.self,from:data) {backgroundTaskRoles=roles}
        if usesService,let data=try? ServicePrivateFiles.read(dataDirectory.appendingPathComponent("fleetbridge/cache.json"),maximumBytes:64*1024*1024),
           let cached=try? JSONDecoder().decode(FleetBridgeSnapshot.self,from:data),cached.protocolVersion==1,cached.state.configuration.isValid {
            serviceSnapshot=cached;feeds=cached.state.feeds
            for id in feeds.keys {feeds[id]?.error="Waiting for FleetBridge"}
            var state=cached.state;state.feeds=feeds;serviceSnapshot=FleetBridgeSnapshot(state:state,epoch:cached.epoch,versions:cached.versions,authorityID:cached.authorityID,sequence:cached.sequence)
        }
        startupMessage=loadNotice.map { AppMessage(title:"Saved Layout Could Not Be Read",message:$0,isError:true) }
        selectedID = loaded.widgets.first?.id
        publisher.onAgentControl={ [weak self] command in
            guard let self else {throw AgentControlError.disabled};return try self.applyAgentControl(command)
        }
    }

    func start() {
        guard pollTask == nil else { return }
        if let startupMessage { presentMessage?(startupMessage);self.startupMessage=nil }
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.refresh()
                try? await Task.sleep(for: .seconds(8))
            }
        }
    }

    func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            self?.saveNow()
        }
    }
    func persistDocument(_ next:DashboardDocument)throws {
        try FileManager.default.createDirectory(at:dataDirectory,withIntermediateDirectories:true)
        let file=dataDirectory.appendingPathComponent("layout.json")
        if layoutNeedsBackup && FileManager.default.fileExists(atPath:file.path) {
            try FileManager.default.copyItem(at:file,to:dataDirectory.appendingPathComponent("layout-backup-"+UUID().uuidString+".json"))
            layoutNeedsBackup=false
        }
        try JSONEncoder().encode(next).write(to:file,options:.atomic)
    }
    func saveNow() {
        do {try persistDocument(document);lastSaveError=nil}
        catch {
            let message="Your changes could not be saved. Check that the Wokintosh data folder is writable.\n\n\(error.localizedDescription)"
            if lastSaveError != message {presentMessage?(AppMessage(title:"Could Not Save Layout",message:message,isError:true));lastSaveError=message}
        }
    }
    /// Persist before publishing so a failed import cannot replace the visible dashboard.
    @discardableResult func applySetup(_ setup:DashboardSetup,machineMapping:[String:String]=[:]) throws -> URL {
        let imported=try setup.applying(to:document,machineMapping:machineMapping)
        // A setup replaces the layout. Matching UUIDs must not grant publication
        // consent to imported content; revoke before the first persistence attempt.
        if !usesService {try publisher.removeSelections(for:publisher.options.selectedWidgetIDs)}
        saveTask?.cancel();saveTask=nil
        do {
            if layoutNeedsBackup {
                let original=dataDirectory.appendingPathComponent("layout.json")
                if FileManager.default.fileExists(atPath:original.path) {
                    try FileManager.default.copyItem(at:original,to:dataDirectory.appendingPathComponent("layout-unreadable-backup-"+UUID().uuidString+".json"))
                }
            }
            let backup=try SetupPersistence.importDocument(imported,replacing:document,in:dataDirectory)
            layoutNeedsBackup=false
            document=imported;selectedID=document.widgets.first?.id
            return backup
        } catch {
            scheduleSave()
            throw error
        }
    }

    var selectedWidget: Widget? { document.widgets.first { $0.id == selectedID } }
    func change(_ id: UUID, _ transform: (inout Widget) -> Void) {
        guard let index = document.widgets.firstIndex(where: { $0.id == id }) else { return }
        transform(&document.widgets[index])
        document.widgets[index].frame = document.widgets[index].frame.clamped(for: document.widgets[index].kind)
    }
    func changeGeometry(_ id: UUID, _ transform: (inout WidgetFrame) -> Void) {
        let snap=document.snapToGrid
        change(id) { widget in
            transform(&widget.frame)
            if snap { widget.frame=DashboardGrid.snappedFrame(widget.frame,kind:widget.kind) }
        }
    }
    func alignWidgetsToGrid() {
        document.widgets=document.widgets.map { original in
            var widget=original;widget.frame=DashboardGrid.snappedFrame(widget.frame,kind:widget.kind);return widget
        }
    }
    func add(_ kind: WidgetKind) {
        let offset = Double(document.widgets.count % 5) * 0.025
        var widget = Widget(kind: kind, frame: WidgetFrame(x: 0.2 + offset, y: 0.2 + offset, width: 0.4, height: kind == .agents ? 0.5 : 0.3).clamped(for: kind))
        if document.snapToGrid { widget.frame=DashboardGrid.snappedFrame(widget.frame,kind:kind) }
        document.widgets.append(widget)
        selectedID = widget.id
    }
    func configure(_ id:UUID) { selectedID=id;openSettings(.widgets) }
    func openSettings(_ tab:SettingsTab) { settingsTab=tab;showSettings?() }
    func activateWidget(_ id:UUID,provider:String?=nil,session:AgentSession?=nil) {
        guard !document.previewMode else {return}
        testWidgetAction(id,provider:provider,session:session)
    }
    func activateAgentWidget(_ id: UUID, row: SessionRow) {
        guard !document.previewMode, !actionInFlight.contains(id) else { return }
        guard document.widgets.first(where: { $0.id == id })?.action.kind == .openAgentApp,
              UserDefaults.standard.bool(forKey: RexAgentLauncher.preferenceKey), row.connected,
              !row.session.isHelper, row.session.parentId == nil,
              ["claude", "codex", "antigravity"].contains(row.session.provider),
              UUID(uuidString: row.session.id) != nil else {
            activateWidget(id, provider: row.session.provider, session: row.session)
            return
        }

        let inventory = serviceSnapshot?.state.feeds ?? feeds
        let sources = inventory.filter { $0.value.connected && $0.value.snapshot?.host.id == row.hostID }
        guard sources.count == 1, let source = sources.first?.key else {
            activateWidget(id, provider: row.session.provider, session: row.session)
            return
        }
        let hosts = serviceSnapshot?.state.configuration.machines ?? document.remoteHosts
        let host = hosts.first { $0.enabled && $0.id.uuidString == source }
        let lookup = ["rex-target", "--provider", row.session.provider, "--session-id", row.session.id]

        actionInFlight.insert(id)
        Task { [weak self] in
            guard let self else { return }
            var opened = false
            if source == "local", let python = await localPython.path(), let collectorURL {
                opened = await RexAgentLauncher.open(collector: python, arguments: [collectorURL.path] + lookup, destination: nil)
            } else if let host, RemoteCommand.isValidDestination(host.destination),
                      RemoteCommand.isValidCollectorPath(host.collectorPath) {
                let path = host.collectorPath.hasPrefix("~/")
                    ? #""$HOME"/"# + RemoteCommand.shellQuote(String(host.collectorPath.dropFirst(2)))
                    : RemoteCommand.shellQuote(host.collectorPath)
                let command = ([path] + lookup.map(RemoteCommand.shellQuote)).joined(separator: " ")
                opened = await RexAgentLauncher.open(collector: "/usr/bin/ssh",
                                                     arguments: RemoteCommand.sshArguments(destination: host.destination, command: command),
                                                     destination: host.destination)
            }
            actionInFlight.remove(id)
            if !opened { activateWidget(id, provider: row.session.provider, session: row.session) }
        }
    }
    /// Also used by the explicit Test action button in the widget inspector.
    func testWidgetAction(_ id:UUID,provider:String?=nil,session:AgentSession?=nil) {
        guard let widget=document.widgets.first(where:{$0.id==id}),!actionInFlight.contains(id) else {return}
        do {
            let targets=try widget.action.targets(provider:provider,session:session)
            guard !targets.isEmpty else {return}
            actionInFlight.insert(id)
            Task { [weak self] in
                guard let self else {return}
                defer {self.actionInFlight.remove(id)}
                do {try await self.actionExecutor.open(targets)}
                catch {self.presentMessage?(AppMessage(title:"Could Not Open Widget Action",message:error.localizedDescription,isError:true))}
            }
        } catch {presentMessage?(AppMessage(title:"Could Not Open Widget Action",message:error.localizedDescription,isError:true))}
    }
    func remove(_ id:UUID) { document.widgets.removeAll { $0.id == id };if selectedID == id { selectedID=document.widgets.first?.id } }
    func removeSelected() { if let selectedID { remove(selectedID) } }
    func duplicate(_ id:UUID) {
        guard var copy=document.widgets.first(where:{$0.id == id}) else { return }
        copy.id=UUID();copy.frame=WidgetFrame(x:copy.frame.x+0.025,y:copy.frame.y+0.025,width:copy.frame.width,height:copy.frame.height).clamped(for:copy.kind)
        if document.snapToGrid { copy.frame=DashboardGrid.snappedFrame(copy.frame,kind:copy.kind) }
        document.widgets.append(copy);selectedID=copy.id
    }
    func duplicateSelected() { if let selectedID { duplicate(selectedID) } }
    func reviewCompletion(_ row:SessionRow) {
        if usesService,!document.previewMode {queueServiceAgentAction(.reviewDone,rowID:row.id);return}
        agentControlAuthority.invalidate(row.id)
        if document.previewMode { reviewedPreviewIDs.insert(row.id) }
        else { document.completions.review(row.id) }
    }
    func isManuallyBlocked(_ row:SessionRow) -> Bool {
        if usesService,!document.previewMode {return serviceSnapshot?.state.blockedSessions.contains(row.id) ?? false}
        return document.previewMode ? blockedPreviewIDs.contains(row.id) : document.blockedSessions.contains(row.id)
    }
    func markBlocked(_ row:SessionRow) {
        if usesService,!document.previewMode {queueServiceAgentAction(.markBlocked,rowID:row.id);return}
        agentControlAuthority.invalidate(row.id)
        if document.previewMode { blockedPreviewIDs.insert(row.id);reviewedPreviewIDs.insert(row.id) }
        else { document.blockedSessions.mark(row);document.completions.review(row.id) }
    }
    func clearManualBlocked(_ row:SessionRow) {
        if usesService,!document.previewMode {queueServiceAgentAction(.clearManualBlocked,rowID:row.id);return}
        agentControlAuthority.invalidate(row.id)
        if document.previewMode { blockedPreviewIDs.remove(row.id) }
        else { document.blockedSessions.clear(row.id) }
    }
    func reviewAllCompletions(for widget:Widget) { if usesService,!document.previewMode {queueServiceAgentAction(.reviewAllDone,widget:widget);return};for row in rows(for:widget) where row.completionPending { reviewCompletion(row) } }
    func resetLayout() { document.widgets = DashboardDocument.defaultLayout.widgets; selectedID = document.widgets.first?.id }

    var hosts: [HostInfo] {
        var result: [String: HostInfo] = [:]
        for feed in feeds.values { if var host = feed.snapshot?.host { host.name=feed.displayName;result[host.id] = host } }
        return result.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
    private func feedRows() -> [SessionRow] {
        var rows:[String:SessionRow]=[:]
        for feed in feeds.values {
            guard let snapshot=feed.snapshot else { continue }
            for session in snapshot.sessions {
                let row=backgroundTaskRoles.applying(to:SessionRow(hostID:snapshot.host.id,hostName:feed.displayName,session:session,connected:feed.connected),at:Date())
                if let old=rows[row.id],old.connected && !row.connected { continue }
                rows[row.id]=row
            }
        }
        return Array(rows.values)
    }
    func rows(for widget:Widget) -> [SessionRow] {
        if usesService,!document.previewMode {return serviceSnapshot?.rows(for:AgentView(widget:widget),at:Date()) ?? []}
        var raw:[String:SessionRow]=[:]
        let connectedHosts=Set(feeds.values.filter(\.connected).compactMap{$0.snapshot?.host.id})
        if document.previewMode {
            for var row in previewRows() {
                if reviewedPreviewIDs.contains(row.id) { row.completionPending=false }
                if blockedPreviewIDs.contains(row.id) { row.session.state = .blocked;row.session.activity="Manually marked blocked";row.completionPending=false }
                raw[row.id]=row
            }
        } else {
            for row in feedRows() { raw[row.id]=row }
            for completion in document.completions.pending where !document.blockedSessions.contains(completion.id) && !document.reportedBlockedSessions.contains(completion.id) {
                if let current=raw[completion.id],current.session.state == .blocked || current.session.goalBlocked == true { continue }
                raw[completion.id]=completion.overlay(on:raw[completion.id],hostConnected:connectedHosts.contains(completion.hostID))
            }
        }
        let completeHosts=Set(feeds.values.filter { $0.connected && ($0.snapshot?.errors?.isEmpty ?? true) }.compactMap{$0.snapshot?.host.id})
        let reported=document.previewMode ? Array(raw.values) : document.reportedBlockedSessions.applying(to:Array(raw.values),connectedHostIDs:completeHosts)
        let rows=document.previewMode ? reported : document.blockedSessions.applying(to:reported,connectedHostIDs:connectedHosts)
        return rows.filter { row in
            if let source=widget.hostID,source != row.hostID { return false }
            if let provider=widget.provider,provider != row.session.provider { return false }
            if !widget.showHelpers && (row.session.isHelper || row.session.parentId != nil) { return false }
            if row.completionPending || row.session.state == .blocked || row.session.goalBlocked == true || isManuallyBlocked(row) { return true }
            if row.session.isMonitoring || !(row.session.background?.activeTasks.isEmpty ?? true) {return true}
            let age=Date().timeIntervalSince(row.session.updatedAt)
            if !widget.showFinished && (row.session.state == .finished || row.session.state == .idle || (row.session.state == .unknown && age>7200)) { return false }
            return !widget.showFinished || age<86400
        }
    }
    func completionPresentation(for widget:Widget,at now:Date=Date())->CompletionPresentation {
        CompletionPresentation.make(rows:rows(for:widget),interval:widget.doneCollapseInterval,at:now)
    }
    func drives(for widget:Widget) -> [DriveReading] {
        let value=system(for:widget).1
        if let drives=value.drives { return drives }
        guard value.diskFreeBytes != nil || value.diskTotalBytes != nil else { return [] }
        return [DriveReading(id:"/",name:"Startup disk",mountPoint:"/",freeBytes:value.diskFreeBytes,totalBytes:value.diskTotalBytes)]
    }
    func selectedDrives(for widget:Widget) -> [DriveReading] {
        let available=drives(for:widget)
        guard let ids=widget.systemOptions.driveIDs else {
            return available.isEmpty ? [DriveReading(id:"/",name:"Startup disk",mountPoint:"/")] : Array(available.prefix(1))
        }
        return ids.map { id in available.first(where:{$0.id == id}) ?? DriveReading(id:id,name:URL(fileURLWithPath:id).lastPathComponent,mountPoint:id) }
    }
    func isLocalNativeSource(_ widget:Widget)->Bool {
        widget.hostID == nil || widget.hostID == feeds["local"]?.snapshot?.host.id
    }
    func setNativeSource(_ id:UUID,hostID:String?) {
        change(id) { widget in
            guard widget.hostID != hostID else {return}
            widget.hostID=hostID
            if widget.kind == .calendar {widget.calendarOptions.calendarIDs=nil}
        }
    }
    func musicSource(for widget:Widget,at now:Date=Date())->MusicSourcePresentation {
        musicSource(hostID:widget.hostID,at:now)
    }
    func musicSource(hostID:String?,at now:Date=Date())->MusicSourcePresentation {
        if document.previewMode {return MusicSourcePresentation(info:NowPlayingInfo(title:"Blue Hour",artist:"Paper Satellites",isPlaying:true,position:137,duration:253,updatedAt:now))}
        let source=nativeSource(hostID:hostID)
        var presentation=NativeSourcePresentation.music(hostID:source.id,feeds:source.feeds,at:now)
        if source.local {
            presentation.source?.name="This Mac"
            if source.feeds["local"]?.snapshot?.sharedSources?.music == nil {
                presentation.info.status="Connect Apple Music in FleetBridge Sources."
                if presentation.source?.state == .notShared {presentation.source?.state = .unavailable}
            }
        }
        if !serviceReady || serviceProblem != nil {presentation.controlID=nil}
        return presentation
    }
    func calendarSource(for widget:Widget,at now:Date=Date())->CalendarSourcePresentation {
        calendarSource(hostID:widget.hostID,at:now)
    }
    func calendarSource(hostID:String?,at now:Date=Date())->CalendarSourcePresentation {
        if document.previewMode {
            let start=Calendar.current.date(byAdding:.day,value:1,to:Calendar.current.startOfDay(for:now))!.addingTimeInterval(9.5*3600)
            return CalendarSourcePresentation(info:CalendarInfo(events:[CalendarEntry(id:"preview",title:"Planning",startDate:start,endDate:start.addingTimeInterval(3600),isAllDay:false,calendarID:"personal",calendarTitle:"Personal")],authorized:true))
        }
        let source=nativeSource(hostID:hostID)
        var presentation=NativeSourcePresentation.calendar(hostID:source.id,feeds:source.feeds,at:now)
        if !source.local {
            if presentation.source?.state == .notShared {
                presentation.info.status="Share selected calendars in FleetBridge Sources on \(presentation.source?.name ?? "the selected Mac")."
            }
            return presentation
        }
        presentation.source?.name="This Mac"
        if source.feeds["local"]?.snapshot?.sharedSources?.calendar == nil {
            presentation.info.status="Connect Calendar in FleetBridge Sources."
            if presentation.source?.state == .notShared {presentation.source?.state = .unavailable}
        }
        if presentation.source?.state == .stale || presentation.source?.state == .offline {
            presentation.info=CalendarInfo(status:presentation.info.status)
        }
        return presentation
    }
    private func nativeSource(hostID:String?) -> (local:Bool,id:String,feeds:[String:FeedStatus]) {
        let localFeed=feeds["local"]
        let localID=localFeed?.snapshot?.host.id
        if hostID == nil || hostID == localID {
            return (true,localID ?? "",localFeed.map {["local":$0]} ?? [:])
        }
        return (false,hostID ?? "",feeds)
    }
    func calendarEvents(for widget:Widget) -> [CalendarEntry] {calendarSource(for:widget).info.events(for:widget.calendarOptions)}

    func performPlayback(_ action:NowPlayingAction,for selection:Widget,presented:MusicSourcePresentation) async throws {
        guard !document.previewMode,let widget=document.widgets.first(where:{$0.id == selection.id}),
              widget.kind == .music,widget.hostID == selection.hostID else {throw FleetMusicError.changed}
        guard let controlID=presented.controlID,presented.allowsPlayback else {throw FleetMusicError.disabled}
        guard serviceReady,serviceProblem==nil,let serviceAccess else {throw FleetBridgeError.unavailable}
        let hostID=isLocalNativeSource(widget) ? feeds["local"]?.snapshot?.host.id : widget.hostID
        guard let hostID,musicSource(for:widget).controlID == controlID else {throw FleetMusicError.changed}
        try await serviceAccess.controlNowPlaying(FleetMusicCommand(hostID:hostID,controlID:controlID,action:action))
    }
    func weather(for widget:Widget)->WeatherInfo {
        let options=widget.weatherOptions
        var place=options.place.trimmingCharacters(in:.whitespacesAndNewlines)
        guard let latitude=options.latitude,let longitude=options.longitude else {return WeatherInfo(place:place)}
        if place.isEmpty {place=String(format:"%.2f, %.2f",latitude,longitude)}
        guard FleetWeatherLocation(id:widget.id,options:options).isValid else {
            return WeatherInfo(status:"Invalid weather location",place:place)
        }
        if let reading=weatherReadings[widget.id],reading.options == options {
            var info=reading.info
            if let weatherProblem {info.status=weatherProblem}
            else if !serviceReady {info.status="FleetBridge unavailable"}
            return info
        }
        if let submittedWeatherLocations,submittedWeatherLocations.count == FleetWeatherLocation.maximumCount,
           !submittedWeatherLocations.contains(where:{$0.id == widget.id}) {
            return WeatherInfo(status:"FleetBridge supports up to \(FleetWeatherLocation.maximumCount) weather locations.",place:place)
        }
        return WeatherInfo(status:weatherProblem ?? (serviceProblem == nil ? "Waiting for weather" : "FleetBridge unavailable"),place:place)
    }

    func searchWeatherPlaces(_ query:String) async throws -> [PlaceResult] {
        guard !document.previewMode,serviceReady,let serviceAccess else {throw FleetBridgeError.unavailable}
        return try await serviceAccess.searchWeatherPlaces(query)
    }

    private func weatherLocations(in document:DashboardDocument)->[FleetWeatherLocation] {
        var locations:[FleetWeatherLocation]=[]
        var included=Set<UUID>()
        for widget in document.widgets where widget.kind == .weather {
            let options=widget.weatherOptions
            let location=FleetWeatherLocation(id:widget.id,options:options)
            guard options.latitude != nil,options.longitude != nil,location.isValid,
                  included.insert(widget.id).inserted else {continue}
            locations.append(location)
            if locations.count == FleetWeatherLocation.maximumCount {break}
        }
        return locations.sorted {$0.id.uuidString<$1.id.uuidString}
    }

    private func weatherLayoutDidChange(from previous:DashboardDocument) {
        guard serviceReady,!document.previewMode,
              previous.previewMode || weatherLocations(in:previous) != weatherLocations(in:document) else {return}
        Task { [weak self] in await self?.refreshWeather() }
    }

    func forgetWeatherConfiguration() {
        submittedWeatherLocations=nil
    }

    var weatherConfigurationPending:Bool {
        !document.previewMode && (weatherConfigurationTask != nil ||
            (serviceReady && submittedWeatherLocations != weatherLocations(in:document)))
    }

    func flushWeatherConfigurationBeforeQuit() async {
        await submitWeatherConfiguration()
        if weatherConfigurationPending {await submitWeatherConfiguration()}
    }

    private func submitWeatherConfiguration() async {
        if let task=weatherConfigurationTask {
            await task.value
            return
        }
        guard weatherConfigurationPending,let serviceAccess else {return}
        let task=Task {
            defer {weatherConfigurationTask=nil}
            while !document.previewMode && serviceReady {
                let locations=weatherLocations(in:document)
                guard locations != submittedWeatherLocations else {return}
                do {
                    try await serviceAccess.configureWeather(locations)
                    submittedWeatherLocations=locations
                } catch {
                    if locations != weatherLocations(in:document) {continue}
                    weatherProblem=error.localizedDescription
                    return
                }
            }
        }
        weatherConfigurationTask=task
        await task.value
    }

    private func refreshWeather() async {
        guard !refreshingWeather,let serviceAccess else {return}
        refreshingWeather=true
        defer {refreshingWeather=false}
        while !document.previewMode && serviceReady {
            await submitWeatherConfiguration()
            let locations=weatherLocations(in:document)
            guard !document.previewMode,serviceReady,submittedWeatherLocations == locations else {return}
            do {
                let readings=locations.isEmpty ? [] : try await serviceAccess.weather()
                guard !document.previewMode,serviceReady else {return}
                if locations != weatherLocations(in:document) {continue}
                let active=Dictionary(uniqueKeysWithValues:locations.map {($0.id,$0.options)})
                weatherReadings=Dictionary(readings.filter {
                    active[$0.id] == $0.options
                }.map {($0.id,$0)},uniquingKeysWith:{first,_ in first})
                weatherProblem=nil
            } catch {
                if locations != weatherLocations(in:document) {continue}
                weatherProblem=error.localizedDescription
            }
            return
        }
    }

    private func scheduleWidgetPublication() {
        widgetPublishTask?.cancel()
        widgetPublishTask=Task { [weak self] in
            try? await Task.sleep(for:.milliseconds(25))
            guard !Task.isCancelled else {return}
            self?.publishWidgets()
        }
    }
    func publishWidgets(at now:Date=Date()) {
        guard !usesService else {return}
        let existing=Set(document.widgets.filter{$0.kind == .agents}.map(\.id))
        do {
            try publisher.removeSelections(for:publisher.options.selectedWidgetIDs.subtracting(existing))
            let payloads=document.widgets.filter{$0.kind == .agents && publisher.options.selectedWidgetIDs.contains($0.id)}.map {widget in
                var observations:[String:Date]=[:]
                for feed in feeds.values {
                    guard let snapshot=feed.snapshot,widget.hostID==nil || widget.hostID==snapshot.host.id else {continue}
                    if let previous=observations[snapshot.host.id],previous>snapshot.generatedAt {continue}
                    observations[snapshot.host.id]=snapshot.generatedAt
                }
                let offline:Int
                if let host=widget.hostID {offline=feeds.values.contains{$0.snapshot?.host.id==host && $0.connected} ? 0 : 1}
                else {offline=feeds.values.filter{!$0.connected}.count}
                var agents=PublishedAgents.make(rows:rows(for:widget),sourceObservations:observations,interval:widget.doneCollapseInterval,showFinished:widget.showFinished,offlineSourceCount:offline,at:now)
                decorateAgentControls(&agents,widgetID:widget.id)
                return PublishedWidget(id:widget.id,name:widgetSettingsName(widget,in:document.widgets),agents:agents)
            }
            try publisher.publish(payloads,publisherName:feeds["local"]?.displayName ?? "Wokintosh",preview:document.previewMode,at:now,finalize:{feed in
                for index in feed.widgets.indices {
                    guard var agents=feed.widgets[index].agents else {continue}
                    self.decorateAgentControls(&agents,widgetID:feed.widgets[index].id)
                    feed.widgets[index].agents=agents
                }
            })
        } catch { /* The publisher presents its own error state; never interrupt the dashboard poll. */ }
    }
    func system(for widget: Widget) -> (String, SystemReading, Bool) {
        if document.previewMode { return ("Build Mac", SystemReading(cpuPercent: 18, memoryUsedBytes: 12*1024*1024*1024, memoryTotalBytes: 24*1024*1024*1024, diskFreeBytes: 241*1024*1024*1024, diskTotalBytes: 512*1024*1024*1024, drives:[DriveReading(id:"/",name:"Macintosh HD",mountPoint:"/",freeBytes:241*1024*1024*1024,totalBytes:512*1024*1024*1024),DriveReading(id:"/Volumes/Archive",name:"Archive",mountPoint:"/Volumes/Archive",freeBytes:700*1024*1024*1024,totalBytes:2*1024*1024*1024*1024)]), true) }
        return SystemPresentation.resolve(hostID: widget.hostID, feeds: feeds)
    }
    var offlineCount: Int { feeds.values.filter { $0.error != nil }.count }
    var collectorURL: URL? { Bundle.main.url(forResource: "wokintosh_agent", withExtension: "py") }
    lazy var bundledCollectorInfo:CollectorInfo? = {
        guard let url=collectorURL,let source=try? Data(contentsOf:url) else{return nil}
        return BundledCollector.info(source:source)
    }()

    func refresh() async {
        guard !refreshing else { return }
        refreshing=true
        defer { refreshing=false }
        if !document.previewMode,usesService {
            await refreshService()
            usage.update(active: document.widgets.contains { $0.kind == .usage },
                         service: serviceReady ? serviceAccess : nil,
                         publisherID: serviceSnapshot?.state.configuration.publishing.publisherID)
            notifyCollectorUpdates()
            await refreshWeather()
            return
        }
        if !document.previewMode {
            await refreshFeeds()
            notifyCollectorUpdates()
            var reported=document.reportedBlockedSessions
            reported.ingest(feedRows(),connectedHostIDs:Set(feeds.values.filter { $0.connected && ($0.snapshot?.errors?.isEmpty ?? true) }.compactMap{$0.snapshot?.host.id}))
            if reported != document.reportedBlockedSessions { document.reportedBlockedSessions=reported }
            let connectedHosts=Set(feeds.values.filter(\.connected).compactMap{$0.snapshot?.host.id})
            let completeHosts=Set(feeds.values.filter { $0.connected && ($0.snapshot?.errors?.isEmpty ?? true) }.compactMap{$0.snapshot?.host.id})
            let reportedRows=document.reportedBlockedSessions.applying(to:feedRows(),connectedHostIDs:completeHosts)
            let completionRows=document.blockedSessions.applying(to:reportedRows,connectedHostIDs:connectedHosts)
            var completions=document.completions;completions.ingest(completionRows,connectedHostIDs:Array(connectedHosts))
            if completions != document.completions { document.completions=completions }
        }
        publishWidgets()
    }
    private func refreshFeeds() async {
        struct Request: Sendable { var id: String; var name: String; var executable: String; var arguments: [String] }
        var requests: [Request] = []
        if let collector = collectorURL, let python = await localPython.path() {
            requests.append(Request(id: "local", name: "This Mac", executable: python, arguments: [collector.path, "snapshot", "--json"]))
        } else { feeds["local"] = FeedStatus(name: "This Mac", error: "Python 3.10 or later, or the bundled collector, is missing") }
        let enabled = document.remoteHosts.filter(\.enabled)
        let allowed = Set(enabled.map { $0.id.uuidString }).union(["local"])
        feeds = feeds.filter { allowed.contains($0.key) }
        for host in enabled {
            if let arguments = RemoteCommand.arguments(destination: host.destination, collectorPath: host.collectorPath) {
                requests.append(Request(id: host.id.uuidString, name: host.name, executable: "/usr/bin/ssh", arguments: arguments))
            } else { feeds[host.id.uuidString] = FeedStatus(name: host.name, error: "Check the SSH destination and collector path") }
        }
        await withTaskGroup(of: (String, String, Snapshot?, String?).self) { group in
            for request in requests {
                group.addTask {
                    do {
                        let snapshot = try await Task.detached(priority:.utility) {
                            let data=try CommandRunner.run(request.executable,arguments:request.arguments,timeout:12)
                            return try Snapshot.decode(data)
                        }.value
                        return (request.id, request.name, snapshot, nil)
                    } catch { return (request.id, request.name, nil, error.localizedDescription) }
                }
            }
            for await (id, name, snapshot, error) in group {
                if id != "local" && !document.remoteHosts.contains(where:{$0.id.uuidString == id && $0.enabled}) { continue }
                if let snapshot { feeds[id] = FeedStatus(name: name, snapshot: snapshot, refreshedAt: Date()) }
                else { var previous = feeds[id] ?? FeedStatus(name: name); previous.error=error; previous.refreshedAt=Date(); feeds[id]=previous }
            }
        }
    }

    func refreshLocalObserver() async throws -> CollectorInstallationOutcome {
        guard let python = await localPython.path(), let collector = collectorURL else {
            throw RunnerError.failed("Install Python 3.10 or later and check that the app’s bundled collector is available.")
        }
        struct Result: Decodable { var status: String; var backupPath: String? }
        let data = try await Task.detached(priority: .utility) {
            try CommandRunner.run(python, arguments: [collector.path, "refresh-observer", "--json"], timeout: 10)
        }.value
        let result = try JSONDecoder().decode(Result.self, from: data)
        guard ["updated", "current", "notInstalled"].contains(result.status) else {
            throw RunnerError.failed("The status observer returned an unknown update status.")
        }
        feeds["local"]?.snapshot?.collector?.observerStatus = result.status == "notInstalled" ? "notInstalled" : "current"
        var details = result.status == "notInstalled" ? "No managed status observer is installed." : "Existing status observer is up to date."
        if let backup = result.backupPath { details += " Previous status observer: \(backup)" }
        return CollectorInstallationOutcome(details: details)
    }

    func installHooks(provider: String) async {
        guard AgentProvider(rawValue: provider) != nil, let python = await localPython.path(), let collector = collectorURL else { presentMessage?(AppMessage(title:"Collector Unavailable",message:"Install Python 3.10 or later, then try enabling observers again after 30 seconds.",isError:true)); return }
        do {
            let helpers=dataDirectory.appendingPathComponent("bin",isDirectory:true)
            try FileManager.default.createDirectory(at:helpers,withIntermediateDirectories:true)
            let installed=helpers.appendingPathComponent("Wokintosh-status-observer.py")
            try Data(contentsOf:collector).write(to:installed,options:.atomic)
            try FileManager.default.setAttributes([.posixPermissions:0o700],ofItemAtPath:installed.path)
            let result = try await Task.detached { try CommandRunner.run(python, arguments: [installed.path, "install-hooks", "--provider", provider], timeout: 5) }.value
            let output=String(data:result,encoding:.utf8) ?? "Observers updated."
            let title=provider == "codex" ? "Review Codex Observers" : "\(AgentProvider.name(for: provider)) Observers Updated"
            presentMessage?(AppMessage(title:title,message:output))
        } catch { presentMessage?(AppMessage(title:"Could Not Update Observers",message:error.localizedDescription,isError:true)) }
    }
    func previewRows() -> [SessionRow] {
        let names=["Calendar sync", "Collector tests", "Window layout", "Auth review", "Acceptance testing", "Music metadata", "Layout persistence", "Release notes", "Parser coverage", "Linux collector", "Artwork cache", "Window placement"]
        return names.enumerated().map { index, title in
            let provider = index == 5 ? "antigravity" : index == 6 ? "opencode" : [0,3,7,9,11].contains(index) ? "claude" : "codex"
            return SessionRow(hostID: index == 4 || index == 5 ? "build-host" : "dev", hostName: index == 4 || index == 5 ? "Build Mac" : "Dev Mini", session: AgentSession(id: "preview-\(index)", provider: provider, title: title, project: "wokintosh", state: index < 2 ? .needsAttention : (index < 4 ? .finished : (index == 4 ? .blocked : .working)), updatedAt: Date().addingTimeInterval(index == 3 ? -7200 : Double(-index*17)), activity: index < 2 ? "Approval needed" : (index < 4 ? "Turn completed" : (index == 4 ? "Manual acceptance pending" : "Working"))),completionPending:index>=2 && index<4,completionObservedAt:Date().addingTimeInterval(index == 3 ? -7200 : -60))
        }
    }
}
