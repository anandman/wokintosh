import AppKit
import SwiftUI
import FleetBridgeCore

struct ConnectionsSettingsView: View {
    @ObservedObject var store: DashboardStore
    @State private var refreshingAccess = false

    var body: some View {
        Form {
            Section("Apple Music") {
                ConnectionStatusLabel(connected: store.native.musicConnected, known: store.native.musicConnectionKnown)
                Text(store.native.music.status).foregroundStyle(.secondary)
                if !store.native.music.artworkStatus.isEmpty { Text(store.native.music.artworkStatus).font(.caption).foregroundStyle(.secondary) }
                if store.native.musicConnected {
                    Toggle("Read Now Playing from Apple Music", isOn: Binding(
                        get: { store.native.musicEnabled },
                        set: { enabled in
                            store.native.musicEnabled = enabled
                            if enabled { Task { await store.native.refresh(document: store.document) } }
                        }
                    ))
                }
                Toggle("Look up missing artwork in Apple’s catalog", isOn: Binding(
                    get: { store.native.musicCatalogArtworkEnabled },
                    set: { enabled in
                        store.native.musicCatalogArtworkEnabled = enabled
                        Task { await store.native.refresh(document: store.document) }
                    }
                ))
                Text("When Music does not expose a cover, send the current title, artist and album to Apple to find a matching cover.")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    Button(store.native.musicConnectionKnown && !store.native.musicConnected ? "Connect Apple Music…" : "Refresh Access") {
                        refreshAccess { if store.native.musicConnectionKnown && !store.native.musicConnected { await store.native.connectMusic() } }
                    }.disabled(refreshingAccess)
                    Button("Manage Permissions…") { openPrivacy("Privacy_Automation") }
                }
                Text("Apple Music must be open to read its current track. Access status is separate from playback.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Calendar") {
                ConnectionStatusLabel(connected: store.native.calendar.authorized)
                Text(store.native.calendar.status).foregroundStyle(.secondary)
                HStack {
                    Button(store.native.calendar.authorized ? "Refresh Access" : "Connect Calendar…") {
                        refreshAccess { if !store.native.calendar.authorized { await store.native.requestCalendarAccess() } }
                    }.disabled(refreshingAccess)
                    Button("Manage Permissions…") { openPrivacy("Privacy_Calendars") }
                }
                Text("Choose calendars, title filters, and event display options in each Calendar widget’s Content settings.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            SourceSharingSettings(store:store,sharing:store.sharing)
            Section {
                Text("Permission is requested only when you connect a source. Weather locations are configured separately for each Weather widget.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }.formStyle(.grouped)
    }

    private func refreshAccess(_ connect: @escaping () async -> Void) {
        refreshingAccess = true
        Task {
            await connect()
            await store.native.refreshConnectionStatus()
            refreshingAccess = false
        }
    }

    private func openPrivacy(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
            NSWorkspace.shared.open(url)
        }
    }
}

struct ConnectionStatusLabel: View {
    let connected: Bool
    var known = true
    var body: some View {
        if known {
            Label(connected ? "Connected" : "Not connected", systemImage: connected ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(connected ? Color.green : Color.secondary)
                .accessibilityLabel(connected ? "Connection access granted" : "Connection access not granted")
        } else {
            Label("Open Apple Music to verify access", systemImage: "questionmark.circle")
                .foregroundStyle(.secondary)
        }
    }
}

@MainActor
struct MachinesSettingsView: View {
    @ObservedObject var store: DashboardStore
    @ObservedObject private var installation: CollectorInstallationController
    @State private var machineName = ""
    @State private var destination = ""
    @State private var collectorPath = "~/.local/bin/wokintosh-agent"
    @State private var message: String?
    @State private var confirmHooks: String?
    @State private var pendingInstalls: [CollectorInstallationTarget] = []
    @State private var otherWorking = false
    @State private var progress = ""

    init(store: DashboardStore) {
        self.store = store
        installation = store.collectorInstallation
    }

    private var working: Bool { otherWorking || installation.isRunning }

    var body: some View {
        Form {
            Section("Machines") {
                Text("FleetBridge collects Agents and System. Connect a Mac or Linux machine using its existing SSH keys and host trust.")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    Text("Collector updates").font(.headline)
                    Spacer()
                    Button("Update All") { pendingInstalls = store.collectorInstallationTargets }
                        .disabled(working || store.collectorInstallationTargets.isEmpty)
                        .help("Update connected machines with an available update, including existing local status observers")
                }
                if !installation.entries.isEmpty {
                    CollectorInstallationActivityView(installation: installation)
                }
                if otherWorking {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(progress).font(.caption)
                    }.accessibilityElement(children: .combine)
                }
                if let message {
                    HStack(alignment: .top) {
                        Text(message).font(.caption).textSelection(.enabled)
                        Spacer()
                        Button { self.message = nil } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.plain).accessibilityLabel("Dismiss machine information")
                    }
                }
                machineRow(id: "local", name: "This Mac", detail: localCollectorStartup, feed: store.feeds["local"])
                SourceHelperSetupButton().disabled(store.document.previewMode)
                if store.collectorUpdate(for:store.feeds["local"]) == .observerUpdateAvailable {
                    Button("Update Status Observer…") { pendingInstalls = [.localObserver] }
                        .disabled(working)
                }
                ForEach(store.document.remoteHosts) { host in
                    VStack(alignment: .leading, spacing: 8) {
                        machineRow(id: host.id.uuidString, name: host.name, detail: host.destination, feed: store.feeds[host.id.uuidString], enabled: host.enabled)
                        HStack {
                            Button(installation.activeTarget?.id == host.id.uuidString ? "Updating…" : store.collectorUpdate(for:store.feeds[host.id.uuidString])?.needsUpdate == true ? "Update…" : "Install / Update…") { pendingInstalls = [.remote(host)] }
                                .help("Upload the bundled collector to this machine’s saved path")
                                .accessibilityLabel("Install or update \(host.name)")
                            Button("Remove", role: .destructive) { store.document.remoteHosts.removeAll { $0.id == host.id } }
                                .accessibilityLabel("Remove \(host.name)")
                        }.disabled(working)
                    }.padding(.vertical, 3)
                }
            }
            Section("Add a remote machine") {
                TextField("Machine name", text: $machineName)
                TextField("SSH alias or user@host", text: $destination)
                TextField("Remote collector path", text: $collectorPath)
                VStack(alignment: .leading, spacing: 8) {
                    Button("Install / Update over SSH…") { if let host = formHost() { pendingInstalls = [.remote(host)] } }
                        .buttonStyle(.borderedProminent)
                        .disabled(destination.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || working)
                    HStack {
                        Button("Connect Existing Collector") { if let host = formHost() { connect(host) } }
                            .disabled(destination.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || working)
                        Menu("Advanced") {
                            Button("Save Collector to File…") { exportCollector() }
                        }.disabled(working)
                        Spacer()
                    }
                }
                Text("Install copies this app’s collector with SCP and verifies Python 3.10+ and a working snapshot. Connect Existing only verifies a collector you already installed. Set up SSH keys and host trust in Terminal first.")
                    .font(.caption).foregroundStyle(.secondary)
                Text("Updates are available when a connected machine differs from this app’s bundled collector. Older collectors cannot report their version. Installing preserves state and hook settings, and refreshes an existing Wokintosh-managed observer copy with a backup. New hooks are enabled separately.")
                    .font(.caption).foregroundStyle(.secondary)
                Button { Task { await store.refresh() } } label: { Label("Refresh Machines", systemImage: "arrow.clockwise") }
                    .disabled(store.refreshing || working)
            }
            .disabled(working)
            Section("Observers on This Mac") {
                Text("Optional named observers report status and preserve existing hooks with backups. These buttons update this Mac only. They never approve, deny, or continue agent work.")
                    .font(.caption).foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(AgentProvider.allCases) { provider in
                        Button("Enable / Update \(provider.title) Observer…") { confirmHooks = provider.rawValue }
                    }
                }.disabled(working)
                Text("Antigravity App/CLI and OpenCode App/CLI are Untested. Antigravity uses lifecycle hooks; OpenCode uses a server plugin. Restart the provider after enabling its observer. Antigravity IDE collection is excluded.")
                    .font(.caption).foregroundStyle(.secondary)
                Text("In Codex /hooks, review each new or changed Wokintosh event command that needs trust. Reload or restart affected clients after updating observers.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onChange(of: store.settingsTab) { _, tab in if tab != .machines { message = nil } }
        .textFieldStyle(.roundedBorder)
        .confirmationDialog(pendingInstalls.count > 1 ? "Update all collectors?" : "Install or update the collector?", isPresented: Binding(
            get: { !pendingInstalls.isEmpty }, set: { if !$0 { pendingInstalls = [] } }
        ), titleVisibility: .visible) {
            Button(pendingInstalls.count > 1 ? "Update All" : pendingInstalls.first == .localObserver ? "Update Status Observer" : "Install / Update over SSH") {
                install(pendingInstalls)
                pendingInstalls = []
            }
            Button("Cancel", role: .cancel) { pendingInstalls = [] }
        } message: {
            if pendingInstalls.count > 1 {
                Text("Update \(pendingInstalls.map(\.name).joined(separator: ", ")) one machine at a time. Existing collectors and managed status observers are backed up before replacement. Each remote collector is verified, with rollback if verification fails. Hook settings and session state are preserved; new hooks are enabled separately.")
            } else if case .remote(let host)? = pendingInstalls.first {
                Text("Copy the bundled collector to \(host.collectorPath) on \(host.destination). If a file already exists there, keep a backup beside it before replacing it. Restore the previous collector if verification fails. Existing collector state and hook settings are preserved. An existing Wokintosh-managed status observer is also updated with a backup; no new hooks are enabled.")
            } else {
                Text("Back up and refresh the existing Wokintosh-managed status observer on This Mac. Existing hook settings and session state are preserved.")
            }
        }
        .confirmationDialog("Enable or update observers on This Mac?", isPresented: Binding(
            get: { confirmHooks != nil }, set: { if !$0 { confirmHooks = nil } }
        ), titleVisibility: .visible) {
            Button("Enable / Update \(AgentProvider.name(for: confirmHooks ?? "")) Observer") {
                if let provider = confirmHooks {
                    otherWorking = true
                    progress = "Updating \(AgentProvider.name(for: provider)) observers on This Mac…"
                    Task {
                        defer { otherWorking = false; progress = "" }
                        await store.installHooks(provider: provider)
                    }
                }
                confirmHooks = nil
            }
            Button("Cancel", role: .cancel) { confirmHooks = nil }
        } message: {
            Text(observerConfirmation)
        }
    }

    private var observerConfirmation: String {
        switch AgentProvider(rawValue: confirmHooks ?? "") {
        case .codex:
            return "Wokintosh adds observational event commands on this Mac and backs up existing settings. Review every new or changed Wokintosh command listed by Codex in /hooks. Restart affected sessions after updating."
        case .claude:
            return "Wokintosh adds observational Claude Code event commands on this Mac and backs up existing settings. Reload or restart affected Claude Code clients after updating."
        case .antigravity:
            return "Add named observational hooks shared by Antigravity App and CLI, with backups of existing settings. Reload or restart the provider. This integration is Untested with live sessions; Antigravity IDE evidence is ignored."
        case .opencode:
            return "Install the Wokintosh OpenCode server plugin and preserve existing settings with backups. The plugin observes session metadata for App and CLI. Restart OpenCode after installation. This integration is Untested with live sessions."
        case nil: return "Choose a provider observer."
        }
    }

    private var localCollectorStartup:String {
        if store.document.previewMode {return "Preview mode"}
        if !store.usesService {return "Local collector runs while Wokintosh is open"}
        if store.serviceReady && store.serviceProblem == nil {return "FleetBridge starts at login"}
        return store.serviceProblem == nil ? "Waiting for FleetBridge" : "FleetBridge unavailable"
    }

    private func machineRow(id: String, name: String, detail: String, feed: FeedStatus?, enabled: Bool = true) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: feed?.connected == true && enabled ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(feed?.connected == true && enabled ? Color.green : Color.secondary)
            VStack(alignment: .leading, spacing: 3) {
                Text(name)
                Text(detail).font(.caption).foregroundStyle(.secondary)
                if id != "local" {Text("SSH collector runs on demand").font(.caption).foregroundStyle(.secondary)}
                Text(!enabled ? "Disabled" : (feed?.error ?? (feed?.connected == true ? "Connected" : "Waiting for collector")))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                if let feed,let snapshot=feed.snapshot {
                    Text("Last successful snapshot \(snapshot.generatedAt.formatted(date:.abbreviated,time:.shortened))")
                        .font(.caption).foregroundStyle(.secondary)
                    if enabled {nativeSourceHealth(feed:feed,snapshot:snapshot)}
                }
                if enabled,let update=store.collectorUpdate(for:feed) {
                    Text(((feed?.snapshot?.collector?.version).map{"Collector \($0) · "} ?? "") + update.message)
                        .font(.caption).foregroundStyle(update.needsUpdate || update == .observerUnavailable ? Color.orange : Color.secondary)
                }
                if let entry = installation.entry(for: id) {
                    CollectorInstallationStatusView(entry: entry)
                }
            }
        }
    }

    @ViewBuilder private func nativeSourceHealth(feed:FeedStatus,snapshot:Snapshot)->some View {
        let sourceFeed=["selected":feed]
        let music=NativeSourcePresentation.music(hostID:snapshot.host.id,feeds:sourceFeed)
        if let status=music.source {
            sourceHealth("Now Playing",status:status,detail:music.allowsPlayback ? "Shared · Playback controls enabled" : "Shared · Read-only",
                         unavailable:music.info.status)
            if let startup=snapshot.sharedSources?.musicStartup {
                Text("\(status.state == .stale || status.state == .offline ? "Last reported Now Playing startup" : "Now Playing startup") · \(musicStartupLabel(startup))")
                    .font(.caption).foregroundStyle(startup == .approvalRequired ? Color.orange : Color.secondary)
            }
        }
        if snapshot.host.platform.lowercased() == "macos" {
            let calendar=NativeSourcePresentation.calendar(hostID:snapshot.host.id,feeds:sourceFeed)
            if let status=calendar.source {
                sourceHealth("Calendar",status:status,detail:"Shared",unavailable:calendar.info.status)
            }
        }
    }

    private func sourceHealth(_ name:String,status:RemoteSourceStatus,detail:String,unavailable:String)->some View {
        let label=status.state == .unavailable && !unavailable.isEmpty ? unavailable : (status.warning ?? detail)
        return Text("\(name) · \(label)").font(.caption)
            .foregroundStyle(status.state == .ready || status.state == .notShared ? Color.secondary : Color.orange)
            .lineLimit(2).help(label)
    }

    private func musicStartupLabel(_ startup:MusicStartup)->String {
        switch startup {
        case .atLogin: return "Starts at login"
        case .manual: return "Start manually"
        case .approvalRequired: return "Login item needs approval"
        case .unknown: return "Unknown"
        }
    }

    private func formHost() -> RemoteHost? {
        let trimmedDestination = destination.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedPath = collectorPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard RemoteCommand.arguments(destination: trimmedDestination, collectorPath: trimmedPath) != nil else {
            report("Check Machine Details", "Use an SSH alias or user@host and an absolute or ~/ collector file path, without shell commands or .. components.")
            return nil
        }
        let trimmedName = machineName.trimmingCharacters(in: .whitespacesAndNewlines)
        var host = store.document.remoteHosts.first { $0.destination == trimmedDestination && $0.collectorPath == trimmedPath }
            ?? RemoteHost(name: trimmedName.isEmpty ? trimmedDestination : trimmedName, destination: trimmedDestination, collectorPath: trimmedPath)
        if !trimmedName.isEmpty { host.name = trimmedName }
        return host
    }

    private func install(_ targets: [CollectorInstallationTarget]) {
        guard !working else { return }
        guard let collector = store.collectorURL else { report("Collector Unavailable", "The app’s bundled collector is missing. Reinstall Wokintosh, then retry."); return }
        message = nil
        Task {
            await installation.run(targets) { target, updateProgress in
                switch target {
                case .localObserver:
                    updateProgress("Updating the existing status observer on This Mac…")
                    return try await store.refreshLocalObserver()
                case .remote(let host):
                    let result = try await RemoteInstaller.install(host: host, collectorURL: collector) { value in
                        Task { @MainActor in updateProgress(value) }
                    }
                    saveConnectedHost(host, snapshot: result.snapshot)
                    var details = "Installed and verified on \(host.name) using Python \(result.pythonVersion)."
                    if let backup = result.backupPath { details += " Previous collector: \(backup)" }
                    if let backup = result.observerBackupPath { details += " Previous status observer: \(backup)" }
                    if let warning = result.cleanupWarning { details += " \(warning)" }
                    return CollectorInstallationOutcome(details: details, hasWarning: result.cleanupWarning != nil)
                }
            }
        }
    }

    private func connect(_ host: RemoteHost) {
        guard !working else { return }
        otherWorking = true
        message = nil
        progress = "Checking the existing collector over SSH…"
        Task {
            defer { otherWorking = false; progress = "" }
            do {
                let snapshot = try await RemoteInstaller.connect(host: host)
                saveConnectedHost(host, snapshot: snapshot)
                if store.settingsTab == .machines { message = "Connected to the existing collector on \(host.name)." }
            } catch { report("Could Not Connect to \(host.name)", error.localizedDescription) }
        }
    }

    private func saveConnectedHost(_ host: RemoteHost, snapshot: Snapshot) {
        if let index = store.document.remoteHosts.firstIndex(where: { $0.id == host.id }) {
            store.document.remoteHosts[index] = host
        } else {
            store.document.remoteHosts.append(host)
        }
        store.feeds[host.id.uuidString] = FeedStatus(name: host.name, snapshot: snapshot, refreshedAt: Date())
        if destination.trimmingCharacters(in: .whitespacesAndNewlines) == host.destination {
            machineName = ""
            destination = ""
        }
    }

    private func report(_ title: String, _ text: String) {
        store.presentMessage?(AppMessage(title: title, message: text, isError: true))
    }

    private func exportCollector() {
        guard let source = store.collectorURL else { report("Collector Unavailable", "The app’s bundled collector is missing."); return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "wokintosh-agent"
        panel.title = "Save Collector to a Local File"
        if panel.runModal() == .OK, let url = panel.url {
            do {
                try Data(contentsOf: source).write(to: url, options: .atomic)
                try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
                message = "Collector saved to \(url.path). Copy it to your machine yourself, then use Connect Existing Collector."
            } catch { report("Could Not Save Collector", error.localizedDescription) }
        }
    }
}
