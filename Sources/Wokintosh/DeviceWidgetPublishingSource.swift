import FleetBridgeCore

struct DeviceWidgetPublishingSource: Identifiable {
    enum Kind { case system, music }

    let id: String
    let name: String
    let available: Bool

    static func choices(for kind: Kind, in state: FleetBridgeState, selectedIDs: [String]) -> [Self] {
        let localKey = "local"
        let enabledKeys = Set(state.configuration.machines.filter(\.enabled).map { $0.id.uuidString }).union([localKey])
        let identifiedFeeds = state.feeds.compactMap { key, feed in
            feed.snapshot.map { (id: $0.host.id, key: key, feed: feed) }
        }
        let feedsByID = Dictionary(grouping: identifiedFeeds, by: { $0.id })
        let selected = Set(selectedIDs)

        return selected.union(feedsByID.keys).compactMap { id in
            let matches = feedsByID[id] ?? []
            let enabled = matches.filter { enabledKeys.contains($0.key) }
            let source = enabled.count == 1 ? enabled.first : nil
            let publication = source?.feed.snapshot?.sharedSources
            let sharesMusic = publication?.music != nil && publication?.musicSharing != MusicSharing.off &&
                (source?.key != localKey || publication?.musicSharing != nil)
            let available = source?.feed.connected == true && (kind == .system || sharesMusic) &&
                DeviceWidgetPublishing(systemHostIDs: [id]).isValid
            guard available || selected.contains(id) else { return nil }

            let name = source?.feed.displayName ?? matches.map { $0.feed.displayName }.min() ?? "Machine \(id.prefix(8))"
            return Self(id: id, name: name, available: available)
        }.sorted { ($0.name.lowercased(), $0.id) < ($1.name.lowercased(), $1.id) }
    }
}
