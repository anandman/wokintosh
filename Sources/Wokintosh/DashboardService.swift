import Foundation
import CryptoKit
import FleetBridgeCore
import FleetBridgeMacTransport
import FleetBridgeHosting

struct DashboardServiceConnection {
    let snapshot:FleetBridgeSnapshot
    let migrationConfirmed:Bool
}
struct PendingMachineEdit {
    let id:UUID
    var machines:[RemoteHost]
    var baseRevision:UUID
}

@MainActor protocol DashboardServiceAccess:AnyObject {
    var warning:String? {get}
    func connect(bootstrap:()throws->ServiceBootstrap)async throws->DashboardServiceConnection
    func fetch()async throws->FleetBridgeSnapshot
    func configure(_ next:FleetBridgeConfiguration,expectedRevision:UUID)async throws->FleetBridgeSnapshot
    func perform(_ command:AgentControlCommand,view:AgentView)async throws->FleetBridgeSnapshot
    func controlNowPlaying(_ command:FleetMusicCommand)async throws
    func configureWeather(_ locations:[FleetWeatherLocation])async throws
    func weather()async throws->[FleetWeatherReading]
    func usage()async throws->UsageFeed
    func searchWeatherPlaces(_ query:String)async throws->[PlaceResult]
    func pairing()async throws->PhonePairing?
    func rotateKey()async throws
}

extension DashboardServiceAccess {
    var warning:String? {nil}
    func usage()async throws->UsageFeed {throw FleetBridgeError.unavailable}
}

@MainActor final class LiveDashboardService:DashboardServiceAccess {
    private(set) var warning:String?
    private let installer=ServiceInstaller()
    private var client:FleetBridgeClient?
    private var nextStatusRead = Date.distantPast
    func connect(bootstrap:()throws->ServiceBootstrap)async throws->DashboardServiceConnection {
        let directory=Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/FleetBridge",isDirectory:true)
        let runtime=Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/fleetbridge")
        _ = try await installer.ensureInstalled(ServiceArtifact(directory:directory,runtime:runtime))
        let client=try await installer.client();self.client=client
        do {
            let snapshot=try await installer.migrateIfNeeded(bootstrap)
            warning=(try? await client.status())?.problem
            nextStatusRead = Date().addingTimeInterval(30)
            return DashboardServiceConnection(snapshot:snapshot,migrationConfirmed:true)
        } catch {
            let failure=error
            let snapshot=try await client.snapshot()
            // Authority may already have moved even if the mobile bind failed.
            // Keep administration usable, but never acknowledge that handoff.
            guard snapshot.state.migration != nil else {throw failure}
            warning=(try? await client.status())?.problem ?? failure.localizedDescription
            return DashboardServiceConnection(snapshot:snapshot,migrationConfirmed:false)
        }
    }
    private func current()throws->FleetBridgeClient {guard let client else {throw FleetBridgeError.unavailable};return client}
    func fetch()async throws->FleetBridgeSnapshot {
        let client=try current(),snapshot=try await client.snapshot()
        if Date() >= nextStatusRead {
            nextStatusRead = Date().addingTimeInterval(30)
            warning = (try? await client.status())?.problem
        }
        return snapshot
    }
    func configure(_ next:FleetBridgeConfiguration,expectedRevision:UUID)async throws->FleetBridgeSnapshot {
        let client=try current(),snapshot=try await client.configure(next,expectedRevision:expectedRevision)
        warning=(try? await client.status())?.problem;return snapshot
    }
    func perform(_ command:AgentControlCommand,view:AgentView)async throws->FleetBridgeSnapshot {try await current().perform(command,view:view)}
    func controlNowPlaying(_ command:FleetMusicCommand)async throws {try await current().controlNowPlaying(command)}
    func configureWeather(_ locations:[FleetWeatherLocation])async throws {try await current().configureWeather(locations)}
    func weather()async throws->[FleetWeatherReading] {try await current().weather()}
    func usage()async throws->UsageFeed {try await current().usage()}
    func searchWeatherPlaces(_ query:String)async throws->[PlaceResult] {try await current().searchWeatherPlaces(query)}
    func pairing()async throws->PhonePairing? {try await current().pairing()}
    func rotateKey()async throws {try await current().rotateKey()}
}

extension AgentView {
    init(widget:DashboardWidget) {
        self.init(id:widget.id,name:"Agents")
        hostID=widget.hostID;provider=widget.provider;showFinished=widget.showFinished;showHelpers=widget.showHelpers;doneCollapseInterval=widget.doneCollapseInterval
    }
}

extension DashboardStore {
    var localServiceDirectory:URL {dataDirectory.appendingPathComponent("fleetbridge",isDirectory:true)}
    /// Only evaluated for the first authority. An established service never
    /// imports this legacy layout, even when another client starts later.
    func makeServiceBootstrap()throws->ServiceBootstrap {
        let marker=localServiceDirectory.appendingPathComponent("migration.json")
        if try ServicePrivateFiles.read(marker,maximumBytes:16384) != nil {throw FleetBridgeError.unavailable}
        var state=FleetBridgeState()
        state.configuration.machines=document.remoteHosts
        state.configuration.publishing.publisherID=publisher.options.publisherID
        state.configuration.publishing.enabled=publisher.options.enabled
        state.configuration.publishing.endpoint=publisher.options.endpoint
        state.configuration.publishing.allowAgentControls=publisher.options.allowAgentControls
        for id in publisher.options.selectedWidgetIDs.sorted(by:{$0.uuidString<$1.uuidString}) {
            var view=document.widgets.first(where:{$0.id==id && $0.kind == .agents}).map(AgentView.init(widget:)) ?? AgentView(id:id,name:"Agents")
            if let widget=document.widgets.first(where:{$0.id==id}) {view.name=widgetSettingsName(widget,in:document.widgets)}
            state.configuration.views.append(view)
        }
        if publisher.options.selectedWidgetIDs.count==128 {state.configuration.views[0].published=false}
        state.feeds=feeds;state.completions=document.completions;state.blockedSessions=document.blockedSessions
        state.reportedBlockedSessions=document.reportedBlockedSessions;state.backgroundRoles=backgroundTaskRoles
        let encoder=JSONEncoder();encoder.outputFormatting = .sortedKeys
        let source=try encoder.encode(document)+encoder.encode(publisher.options)+encoder.encode(backgroundTaskRoles)
        let digest=ServiceArtifact.sha256(source)
        let token=try publisher.migrationToken()
        return ServiceBootstrap(id:UUID(),sourceDigest:digest,state:state,mobileToken:token)
    }
    func backUpServiceInputs()throws {
        let backup=localServiceDirectory.appendingPathComponent("legacy-backup",isDirectory:true)
        try ServicePrivateFiles.prepareDirectory(backup)
        // These are migration/rollback inputs only; never restore them over an
        // established service or include them in a setup export.
        for (name,data) in [("layout.json",try JSONEncoder().encode(document)),("publisher-settings.json",try JSONEncoder().encode(publisher.options)),("background-task-roles.json",try JSONEncoder().encode(backgroundTaskRoles))] {
            let path=backup.appendingPathComponent(name)
            if try ServicePrivateFiles.read(path,maximumBytes:64*1024*1024)==nil {try ServicePrivateFiles.write(data,to:path,maximumBytes:64*1024*1024)}
        }
    }
    func refreshService()async {
        guard let serviceAccess else {return}
        do {
            let snapshot:FleetBridgeSnapshot
            if !serviceReady || serviceNeedsActivation {
                publisher.shutdown()
                let connection=try await serviceAccess.connect {
                    try self.backUpServiceInputs();return try self.makeServiceBootstrap()
                }
                snapshot=connection.snapshot
                serviceNeedsActivation = !connection.migrationConfirmed
                if connection.migrationConfirmed,let receipt=snapshot.state.migration {
                    try ServicePrivateFiles.write(JSONEncoder().encode(receipt),to:localServiceDirectory.appendingPathComponent("migration.json"),maximumBytes:16384)
                }
                forgetWeatherConfiguration()
                serviceReady=true
            } else {snapshot=try await serviceAccess.fetch()}
            applyServiceSnapshot(snapshot);serviceProblem=nil;serviceWarning=serviceAccess.warning
        } catch {
            serviceReady=false;serviceProblem=error.localizedDescription
            markServiceOffline()
        }
    }
    func applyServiceSnapshot(_ snapshot:FleetBridgeSnapshot) {
        var unchanged = false
        if let current=serviceSnapshot,let authority=current.authorityID,authority==snapshot.authorityID,
           let old=current.sequence,let incoming=snapshot.sequence {
            if incoming < old { return }
            unchanged = incoming == old && current.state == snapshot.state && current.epoch == snapshot.epoch
        }
        if !unchanged {
            serviceSnapshot=snapshot;feeds=snapshot.state.feeds;backgroundTaskRoles=snapshot.state.backgroundRoles
        }
        applyingServiceState=true
        if pendingMachineEdit==nil,document.remoteHosts != snapshot.state.configuration.machines {document.remoteHosts=snapshot.state.configuration.machines}
        applyingServiceState=false
        guard !unchanged else { return }
        let destination = localServiceDirectory.appendingPathComponent("cache.json")
        serviceCacheWrites.async {
            try? ServicePrivateFiles.write(JSONEncoder().encode(snapshot), to: destination, maximumBytes: 64 * 1024 * 1024)
        }
    }
    func markServiceOffline() {
        if let cached=serviceSnapshot {
            var state=cached.state
            for id in state.feeds.keys {state.feeds[id]?.error="FleetBridge unavailable"}
            serviceSnapshot=FleetBridgeSnapshot(state:state,epoch:cached.epoch,versions:cached.versions,authorityID:cached.authorityID,sequence:cached.sequence);feeds=state.feeds
        } else {for id in feeds.keys {feeds[id]?.error="FleetBridge unavailable"}}
    }
    func machinesDidChange(from previous:[RemoteHost]) {
        guard usesService,!applyingServiceState,!document.previewMode,previous != document.remoteHosts,serviceSnapshot != nil else {return}
        let base=pendingMachineEdit?.baseRevision ?? serviceSnapshot!.state.configuration.revision
        pendingMachineEdit=PendingMachineEdit(id:UUID(),machines:document.remoteHosts,baseRevision:base)
        machineSaveTask?.cancel()
        machineSaveTask=Task { [weak self] in
            do {try await Task.sleep(for:.milliseconds(250))} catch {return}
            self?.machineSaveTask=nil
            await self?.flushMachineChanges()
        }
    }
    func flushMachineChanges()async {
        machineSaveTask?.cancel();machineSaveTask=nil
        guard usesService,!document.previewMode,!machineWriteInFlight,let serviceAccess,let snapshot=serviceSnapshot,
              let edit=pendingMachineEdit else {return}
        machineWriteInFlight=true
        defer {
            machineWriteInFlight=false
            if pendingMachineEdit != nil {Task { [weak self] in await self?.flushMachineChanges()}}
        }
        var next=snapshot.state.configuration;next.machines=edit.machines
        do {
            let saved=try await serviceAccess.configure(next,expectedRevision:edit.baseRevision)
            if pendingMachineEdit?.id==edit.id {pendingMachineEdit=nil}
            else if pendingMachineEdit?.baseRevision==edit.baseRevision {pendingMachineEdit?.baseRevision=saved.state.configuration.revision}
            applyServiceSnapshot(saved);serviceProblem=nil;serviceWarning=serviceAccess.warning
        } catch {
            pendingMachineEdit=nil;machineSaveTask?.cancel();machineSaveTask=nil
            if let current=try? await serviceAccess.fetch() {applyServiceSnapshot(current)} else {applyServiceSnapshot(snapshot);markServiceOffline()}
            serviceProblem=error.localizedDescription
            presentMessage?(AppMessage(title:"Machine Settings Not Saved",message:error.localizedDescription,isError:true))
        }
    }
    func changeServiceConfiguration(_ edit:(inout FleetBridgeConfiguration)->Void)async throws {
        guard usesService,!document.previewMode,let serviceAccess,let snapshot=serviceSnapshot else {throw FleetBridgeError.unavailable}
        var next=snapshot.state.configuration;edit(&next)
        applyServiceSnapshot(try await serviceAccess.configure(next,expectedRevision:snapshot.state.configuration.revision))
        serviceWarning=serviceAccess.warning
    }
    func changeDeviceWidgetPublishing(_ edit: (inout DeviceWidgetPublishing) -> Void) async throws {
        try await changeServiceConfiguration { configuration in
            var widgets = configuration.publishing.deviceWidgets ?? DeviceWidgetPublishing()
            edit(&widgets)
            configuration.publishing.deviceWidgets = widgets
        }
    }
    func performServiceAgentAction(_ action:AgentControlAction,rowID:String?=nil,widget:DashboardWidget?=nil,taskID:String?=nil,role:BackgroundTaskRole?=nil)async throws {
        guard !document.previewMode,serviceReady,serviceProblem==nil,let serviceAccess,let snapshot=serviceSnapshot else {throw FleetBridgeError.unavailable}
        var view=widget.map(AgentView.init(widget:)) ?? AgentView(id:snapshot.state.configuration.fleetViewID)
        if widget==nil {view.showFinished=true;view.showHelpers=true}
        let agents=snapshot.agents(for:view,local:true,at:Date())
        let row=(agents.rows+(agents.earlierRows ?? [])).first{$0.id==rowID}
        let revision:String?
        switch action {
        case .reviewAllDone:revision=agents.controls?.revision
        case .reviewEarlierDone:revision=agents.earlierControls?.revision
        case .setBackgroundTaskRole:revision=row?.backgroundControls?.revision
        default:revision=row?.controls?.revision
        }
        guard let revision else {throw AgentControlError.conflict}
        let command=AgentControlCommand(publisherID:snapshot.state.configuration.publishing.publisherID,widgetID:view.id,rowID:rowID,action:action,revision:revision,taskID:taskID,taskRole:role)
        applyServiceSnapshot(try await serviceAccess.perform(command,view:view))
    }
    func queueServiceAgentAction(_ action:AgentControlAction,rowID:String?=nil,widget:DashboardWidget?=nil,taskID:String?=nil,role:BackgroundTaskRole?=nil) {
        Task { [weak self] in
            guard let self else {return}
            do {try await performServiceAgentAction(action,rowID:rowID,widget:widget,taskID:taskID,role:role)}
            catch {presentMessage?(AppMessage(title:"Agent Action Unconfirmed",message:error.localizedDescription,isError:true));await refreshService()}
        }
    }
}
