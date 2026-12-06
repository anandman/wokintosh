import XCTest
import FleetBridgeCore
@testable import Wokintosh

@MainActor final class NativeSourceRoutingTests:XCTestCase {
    func testRemoteMusicIsReadOnlyAndNeverUsesLocalTrackWhenMissingOrOffline() throws {
        let dir=directory();defer {try? FileManager.default.removeItem(at:dir)}
        let store=DashboardStore(dataDirectory:dir)
        store.feeds["local"]=FeedStatus(name:"This Mac",snapshot:try snapshot(hostID:"local-fixture",title:"Private local track"))
        var widget=Widget(kind:.music,frame:WidgetFrame(x:0,y:0,width:0.5,height:0.5))
        XCTAssertEqual(store.musicSource(for:widget).info.title,"Private local track")
        XCTAssertFalse(store.musicSource(for:widget).allowsPlayback)
        widget.hostID="remote"
        XCTAssertFalse(store.musicSource(for:widget).info.hasTrack)
        XCTAssertFalse(store.musicSource(for:widget).allowsPlayback)
        store.feeds["remote"]=FeedStatus(name:"Build Mac",snapshot:try snapshot(),error:"SSH disconnected")
        let remote=store.musicSource(for:widget)
        XCTAssertEqual(remote.info.title,"Blue Hour")
        XCTAssertFalse(remote.info.isPlaying)
        XCTAssertEqual(remote.source?.state,.offline)
    }
    func testOnlyFreshOptedInRemoteMusicOffersPlayback() throws {
        let dir=directory();defer {try? FileManager.default.removeItem(at:dir)}
        let store=DashboardStore(dataDirectory:dir,service:FleetBridgeStoreTests.Service())
        store.serviceReady=true
        var widget=Widget(kind:.music,frame:WidgetFrame(x:0,y:0,width:0.5,height:0.5));widget.hostID="remote"
        let now=Date()
        store.feeds["remote"]=FeedStatus(name:"Build Mac",snapshot:try snapshot(at:now))
        XCTAssertFalse(store.musicSource(for:widget,at:now).allowsPlayback)
        store.feeds["remote"]=FeedStatus(name:"Build Mac",snapshot:try snapshot(at:now,controlID:"852f1ae3-2174-41ad-82b2-d66bbacc069a"))
        XCTAssertTrue(store.musicSource(for:widget,at:now).allowsPlayback)
        XCTAssertFalse(store.musicSource(for:widget,at:now.addingTimeInterval(91)).allowsPlayback)
        store.feeds["remote"]?.error="SSH disconnected"
        XCTAssertFalse(store.musicSource(for:widget,at:now).allowsPlayback)
    }
    func testCalendarUsesSelectedRemoteInventoryAndSwitchingSourceResetsOnlyCalendarIDs() throws {
        let dir=directory();defer {try? FileManager.default.removeItem(at:dir)}
        let store=DashboardStore(dataDirectory:dir)
        var widget=Widget(kind:.calendar,frame:WidgetFrame(x:0,y:0,width:0.5,height:0.5))
        widget.calendarOptions.calendarIDs=["local-private"];widget.calendarOptions.excludedTitlePatterns=["Canceled"]
        store.document.widgets=[widget]
        store.feeds["remote"]=FeedStatus(name:"Build Mac",snapshot:try snapshot())
        store.setNativeSource(widget.id,hostID:"remote")
        let selected=try XCTUnwrap(store.document.widgets.first)
        XCTAssertNil(selected.calendarOptions.calendarIDs)
        XCTAssertEqual(selected.calendarOptions.excludedTitlePatterns,["Canceled"])
        XCTAssertEqual(store.calendarSource(for:selected).info.calendars.map(\.id),["work"])
        XCTAssertEqual(store.calendarEvents(for:selected).map(\.id),["planning"])
        XCTAssertTrue(store.calendarSource(for:widget).info.calendars.isEmpty)
    }
    func testExplicitLocalCollectorIdentityRetainsLocalNativeSource() throws {
        let dir=directory();defer {try? FileManager.default.removeItem(at:dir)}
        let store=DashboardStore(dataDirectory:dir)
        store.feeds["local"]=FeedStatus(name:"This Mac",snapshot:try snapshot(hostID:"local-fixture",title:"Local track"))
        var widget=Widget(kind:.music,frame:WidgetFrame(x:0,y:0,width:0.5,height:0.5));widget.hostID="local-fixture"
        XCTAssertEqual(store.musicSource(for:widget).source?.name,"This Mac")
        XCTAssertEqual(store.musicSource(for:widget).info.title,"Local track")
    }
    func testRemotePlaybackCommandIsRejectedBeforeAnyLocalAction() async throws {
        let dir=directory();defer {try? FileManager.default.removeItem(at:dir)}
        let service=FleetBridgeStoreTests.Service()
        let store=DashboardStore(dataDirectory:dir,service:service)
        store.serviceReady=true
        var widget=Widget(kind:.music,frame:WidgetFrame(x:0,y:0,width:0.5,height:0.5));widget.hostID="remote"
        store.document.widgets=[widget]
        store.feeds["local"]=FeedStatus(name:"This Mac",snapshot:try snapshot(hostID:"local-fixture",controlID:"852f1ae3-2174-41ad-82b2-d66bbacc069a"))
        store.feeds["remote"]=FeedStatus(name:"Build Mac",snapshot:try snapshot())
        do {try await store.performPlayback(.pause,for:widget,presented:store.musicSource(for:widget));XCTFail("Missing remote playback permission")}
        catch FleetMusicError.disabled {}
        XCTAssertTrue(service.musicCommands.isEmpty)
    }
    func testRemotePlaybackUsesDisplayedSourceAndExplicitAction() async throws {
        let dir=directory();defer {try? FileManager.default.removeItem(at:dir)}
        let service=FleetBridgeStoreTests.Service()
        let store=DashboardStore(dataDirectory:dir,service:service)
        store.serviceReady=true
        var widget=Widget(kind:.music,frame:WidgetFrame(x:0,y:0,width:0.5,height:0.5));widget.hostID="remote"
        store.document.widgets=[widget]
        store.feeds["remote"]=FeedStatus(name:"Build Mac",snapshot:try snapshot(controlID:"852f1ae3-2174-41ad-82b2-d66bbacc069a"))
        try await store.performPlayback(.pause,for:widget,presented:store.musicSource(for:widget))
        XCTAssertEqual(service.musicCommands,[FleetMusicCommand(hostID:"remote",controlID:"852f1ae3-2174-41ad-82b2-d66bbacc069a",action:.pause)])
    }
    func testRemotePlaybackRejectsReplacedHelperSession() async throws {
        let dir=directory();defer {try? FileManager.default.removeItem(at:dir)}
        let service=FleetBridgeStoreTests.Service()
        let store=DashboardStore(dataDirectory:dir,service:service)
        store.serviceReady=true
        var widget=Widget(kind:.music,frame:WidgetFrame(x:0,y:0,width:0.5,height:0.5));widget.hostID="remote"
        store.document.widgets=[widget]
        store.feeds["remote"]=FeedStatus(name:"Build Mac",snapshot:try snapshot(controlID:"852f1ae3-2174-41ad-82b2-d66bbacc069a"))
        let displayed=store.musicSource(for:widget)
        store.feeds["remote"]?.snapshot=try snapshot(controlID:"852f1ae3-2174-41ad-82b2-d66bbacc069b")
        do {try await store.performPlayback(.next,for:widget,presented:displayed);XCTFail("Stale source should be rejected")}
        catch FleetMusicError.changed {}
        XCTAssertTrue(service.musicCommands.isEmpty)
    }
    func testRemotePlaybackPreservesSourceFailureForTheWidget() async throws {
        let dir=directory();defer {try? FileManager.default.removeItem(at:dir)}
        let service=FleetBridgeStoreTests.Service()
        service.musicError = .unconfirmed
        let store=DashboardStore(dataDirectory:dir,service:service)
        store.serviceReady=true
        var widget=Widget(kind:.music,frame:WidgetFrame(x:0,y:0,width:0.5,height:0.5));widget.hostID="remote"
        store.document.widgets=[widget]
        store.feeds["remote"]=FeedStatus(name:"Build Mac",snapshot:try snapshot(controlID:"852f1ae3-2174-41ad-82b2-d66bbacc069a"))
        do {try await store.performPlayback(.next,for:widget,presented:store.musicSource(for:widget));XCTFail("Source failure was swallowed")}
        catch FleetMusicError.unconfirmed {}
        XCTAssertEqual(store.musicSource(for:widget).info.title,"Blue Hour")
    }

    func testThisMacReadsLocalFleetBridgeCalendarAndAppliesWidgetFilters() throws {
        let dir=directory();defer {try? FileManager.default.removeItem(at:dir)}
        let store=DashboardStore(dataDirectory:dir,service:FleetBridgeStoreTests.Service())
        store.feeds["local"]=FeedStatus(name:"This Mac",snapshot:try snapshot())
        var widget=Widget(kind:.calendar,frame:WidgetFrame(x:0,y:0,width:0.5,height:0.5))
        XCTAssertEqual(store.calendarSource(for:widget).info.calendars.map(\.id),["work"])
        XCTAssertEqual(store.calendarEvents(for:widget).map(\.id),["planning"])
        widget.calendarOptions.excludedTitlePatterns=["PLA"]
        XCTAssertTrue(store.calendarEvents(for:widget).isEmpty)
    }
    func testThisMacUsesManagedMusicWithoutWokintoshAutomationAccess() async throws {
        let dir=directory();defer {try? FileManager.default.removeItem(at:dir)}
        let service=FleetBridgeStoreTests.Service()
        let store=DashboardStore(dataDirectory:dir,service:service)
        store.serviceReady=true
        let widget=Widget(kind:.music,frame:WidgetFrame(x:0,y:0,width:0.5,height:0.5))
        store.document.widgets=[widget]
        store.feeds["local"]=FeedStatus(name:"This Mac",snapshot:try snapshot(controlID:"852f1ae3-2174-41ad-82b2-d66bbacc069a"))
        let displayed=store.musicSource(for:widget)
        XCTAssertEqual(displayed.info.title,"Blue Hour")
        XCTAssertEqual(try XCTUnwrap(displayed.source).name,"This Mac")
        try await store.performPlayback(.next,for:widget,presented:displayed)
        XCTAssertEqual(service.musicCommands,[FleetMusicCommand(hostID:"remote",controlID:"852f1ae3-2174-41ad-82b2-d66bbacc069a",action:.next)])
    }
    private func directory()->URL {FileManager.default.temporaryDirectory.appendingPathComponent("wokintosh-routing-"+UUID().uuidString)}
    private func snapshot(at now:Date=Date(),hostID:String="remote",title:String="Blue Hour",controlID:String?=nil) throws->Snapshot {
        let end=now.addingTimeInterval(3600)
        let format=ISO8601DateFormatter()
        var music:[String:Any]=["available":true,"updatedAt":format.string(from:now),"status":"Playing","title":title,"artist":"Paper Satellites","album":"Evening","position":12,"duration":200,"isPlaying":true]
        if let controlID {music["controlID"]=controlID}
        let event:[String:Any]=["id":"planning","title":"Planning","startDate":format.string(from:now),"endDate":format.string(from:end),"isAllDay":false,"calendarID":"work","calendarTitle":"Work"]
        let calendar:[String:Any]=["available":true,"updatedAt":format.string(from:now),"status":"Upcoming","calendars":[["id":"work","title":"Work","sourceTitle":"Local"]],"events":[event]]
        let shared:[String:Any]=["version":1,"generatedAt":format.string(from:now),"music":music,"calendar":calendar]
        let json:[String:Any]=["schemaVersion":1,"host":["id":hostID,"name":"Build Mac","platform":"macos"],"generatedAt":format.string(from:now),"sessions":[],"system":[:],"sharedSources":shared]
        return try Snapshot.decode(JSONSerialization.data(withJSONObject:json))
    }
}
