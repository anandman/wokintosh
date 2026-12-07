import XCTest
import FleetBridgeCore
import FleetBridgeRuntime
@testable import Wokintosh

@MainActor final class FleetBridgeStoreTests:XCTestCase {
    @MainActor final class Service:DashboardServiceAccess {
        var engine=AgentStateEngine()
        var unavailable=false
        var activationConfirmed=true
        var warning:String? {activationConfirmed ? nil : "Private publishing could not be started"}
        var fetches=0;var configurations=0
        var deferFetch=false
        var pendingFetch:CheckedContinuation<FleetBridgeSnapshot,Never>?
        var savedFetch:FleetBridgeSnapshot?
        var musicCommands:[FleetMusicCommand]=[]
        var musicError:FleetMusicError?
        var weatherConfigurations:[[FleetWeatherLocation]]=[]
        var weatherReadings:[FleetWeatherReading]=[]
        var failWeatherConfiguration=false
        var onWeatherConfiguration:(([FleetWeatherLocation])->Void)?
        var beforeWeatherConfiguration:(() async -> Void)?
        func configureWeather(_ locations:[FleetWeatherLocation])async throws {
            weatherConfigurations.append(locations)
            if failWeatherConfiguration {throw FleetBridgeError.unavailable}
            await beforeWeatherConfiguration?()
            onWeatherConfiguration?(locations)
        }
        func weather()async throws->[FleetWeatherReading] {weatherReadings}
        func searchWeatherPlaces(_ query:String)async throws->[PlaceResult] {[]}
        func connect(bootstrap:()throws->ServiceBootstrap)async throws->DashboardServiceConnection {
            if unavailable {throw FleetBridgeError.unavailable}
            if engine.state.migration==nil {
                let value=try bootstrap();try engine.migrate(value.state,id:value.id,sourceDigest:value.sourceDigest)
            }
            return DashboardServiceConnection(snapshot:engine.snapshot,migrationConfirmed:activationConfirmed)
        }
        func fetch()async throws->FleetBridgeSnapshot {
            fetches+=1;if unavailable {throw FleetBridgeError.unavailable}
            if deferFetch {
                savedFetch=engine.snapshot
                return await withCheckedContinuation {pendingFetch=$0}
            }
            return engine.snapshot
        }
        func configure(_ next:FleetBridgeConfiguration,expectedRevision:UUID)async throws->FleetBridgeSnapshot {
            try Task.checkCancellation();configurations+=1;try engine.updateConfiguration(next,expectedRevision:expectedRevision);return engine.snapshot
        }
        func perform(_ command:AgentControlCommand,view:AgentView)async throws->FleetBridgeSnapshot {try engine.apply(command,origin:.local(view));return engine.snapshot}
        func controlNowPlaying(_ command:FleetMusicCommand)async throws {
            musicCommands.append(command)
            if let musicError {throw musicError}
        }
        func pairing()async throws->PhonePairing? {nil}
        func rotateKey()async throws {}
    }
    func fixture()throws->(DashboardStore,Service,URL) {
        let directory=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock {try? FileManager.default.removeItem(at:directory)}
        let service=Service()
        var config=service.engine.state.configuration;config.publishing.enabled=true;config.publishing.allowAgentControls=true
        try service.engine.updateConfiguration(config,expectedRevision:config.revision)
        let session=AgentSession(id:"fixture",provider:"codex",title:"Fixture",project:"/fixture",state:.working,updatedAt:Date())
        var snapshot=Snapshot(schemaVersion:1,host:HostInfo(id:"fixture-mac",name:"Fixture",platform:"macos"),generatedAt:Date(),sessions:[session],system:SystemReading())
        try service.engine.ingest(["local":FeedStatus(name:"Fixture",snapshot:snapshot,refreshedAt:Date())])
        snapshot.sessions[0].state = .finished;snapshot.sessions[0].updatedAt=Date()
        try service.engine.ingest(["local":FeedStatus(name:"Fixture",snapshot:snapshot,refreshedAt:Date())])
        let store=DashboardStore(dataDirectory:directory,service:service);store.document.widgets=[]
        return (store,service,directory)
    }
    func testAgentsStayPublishedAfterLastWidgetRemoved()async throws {
        let (store,service,_)=try fixture();await store.refresh()
        store.add(.agents);store.remove(try XCTUnwrap(store.document.widgets.first).id)
        store.publishWidgets()
        XCTAssertTrue(store.document.widgets.isEmpty)
        XCTAssertEqual(try service.engine.feed().widgets.first?.name,"Fleet")
        XCTAssertEqual(try service.engine.feed().widgets.first?.agents?.rows.count,1)
    }
    func testLayoutResetAndSetupImportDoNotDeleteServiceViews()async throws {
        let (store,service,_)=try fixture();await store.refresh()
        try await store.changeDeviceWidgetPublishing { $0.systemHostIDs = ["fixture-mac"] }
        let before=service.engine.state.configuration
        store.resetLayout()
        _ = try store.applySetup(DashboardSetup.export(document:DashboardDocument(widgets:[]),kind:.template))
        await store.flushMachineChanges()
        XCTAssertEqual(service.engine.state.configuration.views,before.views)
        XCTAssertEqual(service.engine.state.configuration.publishing,before.publishing)
    }
    func testDeviceWidgetPublishingConsentSavesAndClearsWithoutEnteringExports() async throws {
        let (store, service, _) = try fixture()
        await store.refresh()
        let before = service.engine.state.configuration
        let kinds: [SetupExportKind] = [.setup, .template]
        let beforeExports = try kinds.map { try DashboardSetup.export(document: store.document, kind: $0).encoded() }
        XCTAssertNil(before.publishing.deviceWidgets)

        try await store.changeDeviceWidgetPublishing {
            $0.musicHostIDs = ["music-mac"]
            $0.systemHostIDs = ["fixture-mac"]
            $0.allowMusicControls = true
        }
        let enabled = service.engine.state.configuration
        XCTAssertEqual(enabled.publishing.deviceWidgets, DeviceWidgetPublishing(
            musicHostIDs: ["music-mac"], systemHostIDs: ["fixture-mac"], allowMusicControls: true
        ))
        XCTAssertNotEqual(enabled.revision, before.revision)
        XCTAssertEqual(enabled.publishing.publisherID, before.publishing.publisherID)
        XCTAssertEqual(enabled.publishing.allowAgentControls, before.publishing.allowAgentControls)
        XCTAssertEqual(enabled.views, before.views)
        XCTAssertEqual(try kinds.map { try DashboardSetup.export(document: store.document, kind: $0).encoded() }, beforeExports)

        try await store.changeDeviceWidgetPublishing { $0 = DeviceWidgetPublishing() }
        XCTAssertEqual(service.engine.state.configuration.publishing.deviceWidgets, DeviceWidgetPublishing())
    }
    func testDashboardAndMobileReviewShareAuthority()async throws {
        let (store,service,_)=try fixture();await store.refresh()
        let widget=Widget(kind:.agents,frame:WidgetFrame(x:0,y:0,width:1,height:1))
        let row=try XCTUnwrap(store.rows(for:widget).first)
        try await store.performServiceAgentAction(.reviewDone,rowID:row.id)
        XCTAssertTrue(service.engine.state.completions.pending.isEmpty)
        XCTAssertEqual(try service.engine.feed().widgets.first?.agents?.doneCount,0)
        XCTAssertTrue(store.rows(for:widget).isEmpty)
    }
    func testDelayedRefreshCannotRestoreReviewedNotice()async throws {
        let (store,service,_)=try fixture();await store.refresh()
        let widget=Widget(kind:.agents,frame:WidgetFrame(x:0,y:0,width:1,height:1))
        let row=try XCTUnwrap(store.rows(for:widget).first)
        service.deferFetch=true
        let refresh=Task {await store.refresh()}
        while service.pendingFetch==nil {await Task.yield()}
        try await store.performServiceAgentAction(.reviewDone,rowID:row.id)
        service.pendingFetch?.resume(returning:try XCTUnwrap(service.savedFetch));service.pendingFetch=nil
        await refresh.value
        XCTAssertTrue(store.rows(for:widget).isEmpty)
    }
    func testUnavailableServiceShowsCachedOfflineWithoutSecondPoller()async throws {
        let (store,service,_)=try fixture();await store.refresh()
        let observed=store.feeds["local"]?.snapshot?.generatedAt
        service.unavailable=true;await store.refresh()
        XCTAssertFalse(store.feeds["local"]?.connected ?? true)
        XCTAssertEqual(store.feeds["local"]?.snapshot?.generatedAt,observed)
        XCTAssertNotNil(store.serviceProblem)
        XCTAssertEqual(store.serviceSnapshot?.state.feeds["local"]?.snapshot?.host.id,"fixture-mac")
    }
    func testUnconfirmedPublishingKeepsDesktopAuthorityWithoutAcknowledgingHandoff()async throws {
        let (store,service,directory)=try fixture();service.activationConfirmed=false
        await store.refresh()
        XCTAssertTrue(store.serviceReady);XCTAssertTrue(store.serviceNeedsActivation)
        XCTAssertNotNil(store.serviceWarning)
        let marker=directory.appendingPathComponent("fleetbridge/migration.json")
        XCTAssertFalse(FileManager.default.fileExists(atPath:marker.path))
        let row=try XCTUnwrap(store.serviceSnapshot?.rows(at:Date()).first)
        try await store.performServiceAgentAction(.reviewDone,rowID:row.id)
        XCTAssertTrue(service.engine.state.completions.pending.isEmpty)
        service.activationConfirmed=true;await store.refresh()
        XCTAssertFalse(store.serviceNeedsActivation);XCTAssertTrue(FileManager.default.fileExists(atPath:marker.path))
    }
    func testRefreshDuringDebouncePreservesPendingMachineEdit()async throws {
        let (store,service,_)=try fixture();await store.refresh()
        let machine=RemoteHost(name:"Pending fixture",destination:"fixture-alias")
        store.document.remoteHosts.append(machine)
        try service.engine.ingest(service.engine.state.feeds)
        await store.refresh()
        XCTAssertEqual(store.document.remoteHosts,[machine])
        await store.flushMachineChanges()
        XCTAssertEqual(service.engine.state.configuration.machines,[machine])
    }
    func testRefreshDuringPendingEditDoesNotSilentlyRebaseConfiguration()async throws {
        let (store,service,_)=try fixture();await store.refresh()
        let machine=RemoteHost(name:"Pending fixture",destination:"fixture-alias")
        store.document.remoteHosts.append(machine)
        var external=service.engine.state.configuration;external.views[0].name="Changed by another client"
        try service.engine.updateConfiguration(external,expectedRevision:external.revision)
        await store.refresh();await store.flushMachineChanges()
        XCTAssertTrue(service.engine.state.configuration.machines.isEmpty)
        XCTAssertNotNil(store.serviceProblem)
        XCTAssertTrue(store.document.remoteHosts.isEmpty)
    }
    func testMachineEditsCommitAfterDebounce()async throws {
        let (store,service,_)=try fixture();await store.refresh()
        let machine=RemoteHost(name:"Fixture remote",destination:"fixture-alias")
        store.document.remoteHosts.append(machine)
        try await Task.sleep(for:.milliseconds(400))
        XCTAssertEqual(service.engine.state.configuration.machines,[machine])
    }
    func testMachineEditsUseCheckedServiceConfiguration()async throws {
        let (store,service,_)=try fixture();await store.refresh()
        let machine=RemoteHost(name:"Fixture remote",destination:"fixture-alias")
        store.document.remoteHosts.append(machine)
        await store.flushMachineChanges()
        XCTAssertEqual(service.engine.state.configuration.machines,[machine])
        XCTAssertEqual(service.configurations,1)
        let stale=try XCTUnwrap(store.serviceSnapshot).state.configuration
        var external=stale;external.views[0].name="Changed elsewhere"
        try service.engine.updateConfiguration(external,expectedRevision:stale.revision)
        store.document.remoteHosts=[];await store.flushMachineChanges()
        XCTAssertEqual(service.engine.state.configuration.machines,[machine])
        XCTAssertEqual(store.document.remoteHosts,[machine])
    }
    struct EmptyCredentials:PublisherCredentialStore {
        func load(account:String)throws->String? {nil}
        func save(_ token:String,account:String)throws {}
    }
    func testMigrationRetainsMaximumLegacySelectionsAndSeparateFleet()throws {
        let directory=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {try? FileManager.default.removeItem(at:directory)}
        let publisher=WidgetPublisher(directory:directory,credentials:EmptyCredentials(),servesNetwork:false)
        let store=DashboardStore(dataDirectory:directory,publisher:publisher,service:Service())
        let widgets=(0..<128).map{_ in Widget(kind:.agents,frame:WidgetFrame(x:0,y:0,width:1,height:1))}
        var options=publisher.options;options.selectedWidgetIDs=Set(widgets.map(\.id))
        try publisher.setOptions(options,widgets:widgets)
        store.document.widgets=[]
        let state=try store.makeServiceBootstrap().state
        XCTAssertTrue(state.configuration.isValid)
        XCTAssertEqual(state.configuration.views.count,129)
        XCTAssertEqual(state.configuration.views.filter(\.published).count,128)
        XCTAssertTrue(options.selectedWidgetIDs.isSubset(of:Set(state.configuration.views.map(\.id))))
    }
    func testMigrationKeepsLayoutNativeConsentAndOldViewIDWithoutAnySelectedWidget()throws {
        let directory=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {try? FileManager.default.removeItem(at:directory)}
        let publisher=WidgetPublisher(directory:directory,credentials:EmptyCredentials(),servesNetwork:false)
        let store=DashboardStore(dataDirectory:directory,publisher:publisher,service:Service())
        store.document.widgets=[]
        let layout=store.document
        let legacySettings=directory.appendingPathComponent("sharing-settings.json")
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        let sharing=Data(#"{"shareMusic":false,"shareCalendar":true,"calendarIDs":["work"]}"#.utf8)
        try sharing.write(to:legacySettings)
        let transfer=try store.makeServiceBootstrap()
        XCTAssertEqual(transfer.state.configuration.views.map(\.name),["Fleet"])
        XCTAssertEqual(transfer.state.configuration.publishing.enabled,false)
        XCTAssertEqual(store.document,layout);XCTAssertEqual(try Data(contentsOf:legacySettings),sharing)
        let oldID=UUID();var options=publisher.options;options.selectedWidgetIDs=[oldID]
        var old=Widget(kind:.agents,frame:WidgetFrame(x:0,y:0,width:1,height:1));old.id=oldID
        try publisher.setOptions(options,widgets:[old]);store.document.widgets=[old]
        let second=try store.makeServiceBootstrap()
        XCTAssertTrue(second.state.configuration.views.contains{$0.id==oldID})
    }
}
