import FleetBridgeCore
import XCTest
@testable import Wokintosh

final class DeviceWidgetPublishingSourceTests: XCTestCase {
    func testSystemAndMusicOfferDifferentSources() {
        let remote = RemoteHost(name: "Studio", destination: "studio")
        var state = FleetBridgeState()
        state.configuration.machines = [remote]
        state.feeds = [
            "local": feed("local-mac", name: "This Mac", sharing: .off),
            remote.id.uuidString: feed("studio-mac", name: remote.name, sharing: .readOnly)
        ]

        let system = DeviceWidgetPublishingSource.choices(for: .system, in: state, selectedIDs: [])
        let music = DeviceWidgetPublishingSource.choices(for: .music, in: state, selectedIDs: [])

        XCTAssertEqual(Set(system.map(\.id)), ["local-mac", "studio-mac"])
        XCTAssertEqual(music.map(\.id), ["studio-mac"])
        XCTAssertTrue(music.allSatisfy(\.available))
    }

    func testSelectedOfflineDisabledAndRemovedMachinesCanStillBeCleared() {
        var remote = RemoteHost(name: "Studio", destination: "studio")
        remote.enabled = false
        let unselected = RemoteHost(name: "Office", destination: "office")
        var state = FleetBridgeState()
        state.configuration.machines = [remote, unselected]
        state.feeds = [
            "local": feed("local-mac", name: "This Mac", error: "Offline", sharing: .controls),
            remote.id.uuidString: feed("studio-mac", name: remote.name, sharing: .controls),
            unselected.id.uuidString: feed("office-mac", name: unselected.name, error: "Offline", sharing: .controls)
        ]
        let selected = ["local-mac", "studio-mac", "removed-mac"]

        let music = DeviceWidgetPublishingSource.choices(for: .music, in: state, selectedIDs: selected)

        XCTAssertEqual(Set(music.map(\.id)), Set(selected))
        XCTAssertFalse(music.contains(where: \.available))
        XCTAssertEqual(music.first(where: { $0.id == "studio-mac" })?.name, remote.name)
    }

    func testDuplicateEnabledCollectorsCannotGrantAccess() {
        let alias = RemoteHost(name: "Alias", destination: "alias")
        var state = FleetBridgeState()
        state.configuration.machines = [alias]
        state.feeds = [
            "local": feed("same-mac", name: "This Mac", sharing: .controls),
            alias.id.uuidString: feed("same-mac", name: alias.name, sharing: .controls)
        ]

        XCTAssertTrue(DeviceWidgetPublishingSource.choices(for: .system, in: state, selectedIDs: []).isEmpty)
        let selected = DeviceWidgetPublishingSource.choices(for: .music, in: state, selectedIDs: ["same-mac"])
        XCTAssertEqual(selected.map(\.id), ["same-mac"])
        XCTAssertFalse(selected.contains(where: \.available))
    }

    private func feed(_ id: String, name: String, error: String? = nil, sharing: MusicSharing) -> FeedStatus {
        let date = Date()
        let sources = SharedSourcesSnapshot(
            generatedAt: date,
            music: SharedMusic(info: NowPlayingInfo(), available: false, at: date),
            musicSharing: sharing
        )
        let snapshot = Snapshot(
            schemaVersion: 1,
            host: HostInfo(id: id, name: name, platform: "macos"),
            generatedAt: date,
            sessions: [],
            system: SystemReading(),
            sharedSources: sources
        )
        return FeedStatus(name: name, snapshot: snapshot, error: error, refreshedAt: date)
    }
}
