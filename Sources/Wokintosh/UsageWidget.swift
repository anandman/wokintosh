import SwiftUI
import FleetBridgeCore

@MainActor final class DashboardUsage: ObservableObject {
    @Published private(set) var feed: UsageFeed?
    @Published private(set) var unavailable = false
    private var publisherID: UUID?
    private var nextReadAt = Date.distantPast
    private var read: Task<Void, Never>?

    func update(active: Bool, service: (any DashboardServiceAccess)?, publisherID: UUID?) {
        if !active || self.publisherID != publisherID {
            read?.cancel()
            read = nil
            if feed != nil { feed = nil }
            nextReadAt = .distantPast
            self.publisherID = active ? publisherID : nil
        }
        guard active else { return }
        guard let service, let publisherID else {
            if !unavailable { unavailable = true }
            return
        }
        guard read == nil, Date.now >= nextReadAt else { return }
        nextReadAt = Date.now.addingTimeInterval(feed?.sources.isEmpty == false ? 30 : 10)
        read = Task { [weak self] in
            let next = try? await service.usage()
            guard let self, !Task.isCancelled else { return }
            self.read = nil
            if let next, next.publisherID == publisherID {
                if self.feed != next { self.feed = next }
                if self.unavailable { self.unavailable = false }
            } else if !self.unavailable {
                self.unavailable = true
            }
        }
    }
}

struct UsageWidget: View {
    @ObservedObject var usage: DashboardUsage
    let textScale: Double

    var body: some View {
        Group {
            if let feed = usage.feed, !feed.sources.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 9) {
                        if usage.unavailable { status("Offline · Showing last reading") }
                        ForEach(feed.sources) { source in
                            Text(source.name).font(retroFont(16 * textScale)).lineLimit(1)
                            if source.unavailable { status("Source offline") }
                            ForEach(source.providers) { provider in
                                providerReading(provider)
                            }
                        }
                    }
                    .padding(8)
                }
            } else {
                status(usage.unavailable ? "Usage unavailable from FleetBridge" : "Waiting for CodexBar usage")
                    .padding(8)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func providerReading(_ provider: UsageFeed.Provider) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text(provider.name).font(retroFont(15 * textScale)).lineLimit(1)
                Spacer(minLength: 0)
                if let observedAt = provider.observedAt {
                    Text(Date(timeIntervalSince1970: observedAt), style: .time)
                        .font(retroFont(11 * textScale, bold: false))
                        .foregroundStyle(.secondary)
                        .help("Usage reading time")
                }
            }
            if provider.unavailable { status("Usage source unavailable") }
            ForEach(Array(provider.windows.enumerated()), id: \.offset) { _, window in
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(window.label).lineLimit(1)
                        Spacer(minLength: 0)
                        Text(window.remaining.map { "\(Int($0.rounded()))% left" } ?? "Unavailable")
                            .monospacedDigit()
                    }
                    .font(retroFont(13 * textScale, bold: false))
                    if let remaining = window.remaining {
                        RetroProgress(fraction: remaining / 100, tint: .retroPurple)
                            .frame(height: max(4, 5 * textScale))
                            .accessibilityHidden(true)
                    }
                    if let reset = window.resetsAt {
                        Text("Resets \(Date(timeIntervalSince1970: reset), style: .relative)")
                            .font(retroFont(11 * textScale, bold: false))
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private func status(_ message: String) -> some View {
        Text(message).font(retroFont(14 * textScale, bold: false)).foregroundStyle(.secondary)
    }
}
