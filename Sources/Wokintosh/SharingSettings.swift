import SwiftUI
import FleetBridgeCore

struct MusicWidgetSettings:View {
    @ObservedObject var store:DashboardStore
    let widget:DashboardWidget
    var body:some View {
        let presentation=store.musicSource(for:widget)
        Form {
            Section("Now Playing") {
                WidgetMachinePicker(store:store,widget:widget)
                if let source=presentation.source {
                    let local=store.isLocalNativeSource(widget)
                    Text(local ? "Managed by FleetBridge Sources" : (presentation.allowsPlayback ? "Playback controls for \(source.name)" : "Read-only from \(source.name)")).font(.callout)
                    if let warning=source.warning {Text(warning).foregroundStyle(.orange)}
                    Text(presentation.info.status).foregroundStyle(.secondary)
                    if local {
                        SourceHelperSetupButton().disabled(store.document.previewMode)
                    } else {
                        if !presentation.allowsPlayback {Text(remoteSetup(for:source)).font(.caption).foregroundStyle(.secondary)}
                        Button("Manage Machines…") {store.openSettings(.machines)}
                    }
                } else {
                    Text(presentation.info.status).foregroundStyle(.secondary)
                }
            }
            Section {
                Text("Shows the selected machine’s current track and album artwork. Remote playback controls require permission on the source machine.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }.formStyle(.grouped)
    }

    private func remoteSetup(for source:RemoteSourceStatus)->String {
        if source.state == .offline {return "Check the SSH connection to \(source.name) in Machines."}
        if source.state == .stale {return "Check that the Now Playing source is running on \(source.name), then refresh Machines."}
        let platform=store.feeds.values.first{$0.snapshot?.host.id == widget.hostID}?.snapshot?.host.platform
        if platform?.lowercased() == "linux" {
            return "On \(source.name), enable sharing with wokintosh-agent now-playing-source enable. Add --allow-controls to allow playback controls. Update its collector in Machines if needed."
        }
        return "On \(source.name), open Connections and choose Set Up FleetBridge Sources. Enable Now Playing sharing and choose whether to allow playback controls. Update its collector in Machines if needed."
    }
}
