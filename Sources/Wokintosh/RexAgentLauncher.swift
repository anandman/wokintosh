import AppKit
import FleetBridgeCore
import FleetBridgeMacTransport
import Foundation

enum RexAgentLauncher {
    static let preferenceKey = "preferRexAgentLaunch"
    static let clientLabelKey = "rexAgentClientLabel"
    private static let bundleID = "com.superlogical.rex"

    struct Target: Decodable, Sendable {
        let sessionID: String
        let blockID: String
        let foregroundPID: Int32

        var isValid: Bool {
            RexAgentLauncher.objectID(sessionID, kind: "session")
                && RexAgentLauncher.objectID(blockID, kind: "block")
                && foregroundPID > 1
        }
    }

    private struct Clients: Decodable {
        struct Client: Decodable {
            struct Info: Decodable {
                let kind: String
                let platform: String
                let label: String?
            }
            let client_id: String
            let info: Info?
        }
        let clients: [Client]
    }

    private struct Blocks: Decodable {
        struct Block: Decodable {
            let block_id: String
            let window_id: String?
        }
        let blocks: [Block]
    }

    private struct ProcessStatus: Decodable {
        struct Foreground: Decodable { let pid: Int32 }
        let foreground: Foreground?
    }

    private enum LookupError: Error { case unverified }

    @MainActor static func open(collector: String, arguments: [String], destination: String?) async -> Bool {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return false }
        let executable = app.appendingPathComponent("Contents/Helpers/Rex Server.rex/Contents/MacOS/rex").path
        guard FileManager.default.isExecutableFile(atPath: executable) else { return false }
        let configured = UserDefaults.standard.string(forKey: clientLabelKey)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let label = configured.flatMap { $0.isEmpty ? nil : $0 } ?? Host.current().localizedName
        guard let label else { return false }
        let routed = await Task.detached(priority: .userInitiated) {
            do {
                let data = try CommandRunner.run(collector, arguments: arguments, timeout: 5, maxBytes: 4096)
                let target = try JSONDecoder().decode(Target.self, from: data)
                let clearRexEnvironment = ProcessInfo.processInfo.environment.keys.sorted().filter { $0.hasPrefix("REX_") }
                    .flatMap { ["-u", $0] }
                try navigate(target, destination: destination, clientLabel: label) { args in
                    try CommandRunner.run("/usr/bin/env", arguments: clearRexEnvironment + [executable] + args,
                                          timeout: 3, maxBytes: 256 * 1024)
                }
                return true
            } catch { return false }
        }.value
        guard routed else { return false }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        return (try? await NSWorkspace.shared.openApplication(at: app, configuration: configuration)) != nil
    }

    static func navigate(_ target: Target, destination: String?, clientLabel: String,
                         run: ([String]) throws -> Data) throws {
        guard target.isValid, !clientLabel.isEmpty else { throw LookupError.unverified }
        var base = ["--autostart=false", "--timeout=1s"]
        if let destination {
            guard RemoteCommand.isValidDestination(destination) else { throw LookupError.unverified }
            base += ["-S", "ssh://" + RemoteCommand.scpDestination(destination)]
        }

        let decoder = JSONDecoder()
        let clients = try decoder.decode(Clients.self, from: run(base + ["client", "ls", "--json"]))
        let matches = clients.clients.filter { $0.info?.kind == "app" && $0.info?.platform == "macos" && $0.info?.label == clientLabel }
        guard matches.count == 1, let client = matches.first?.client_id, objectID(client, kind: "client") else {
            throw LookupError.unverified
        }

        let listing = try decoder.decode(Blocks.self, from: run(base + ["block", "ls", "-s", target.sessionID, "--json"]))
        let panes = listing.blocks.filter { $0.block_id == target.blockID }
        guard panes.count == 1, let window = panes.first?.window_id, objectID(window, kind: "window") else {
            throw LookupError.unverified
        }

        let process = try decoder.decode(ProcessStatus.self, from: run(base + ["block", "call", "-b", target.blockID, "process"]))
        guard process.foreground?.pid == target.foregroundPID else { throw LookupError.unverified }
        _ = try run(base + ["-C", client, "do", "session.select", "session_id=" + target.sessionID, "window_id=" + window])
        _ = try run(base + ["api", "call", "-s", target.sessionID, "session.focus_block", "block_id=" + target.blockID])
    }

    private static func objectID(_ value: String, kind: String) -> Bool {
        let prefix = kind + ":"
        guard value.hasPrefix(prefix) else { return false }
        return UUID(uuidString: String(value.dropFirst(prefix.count))) != nil
    }
}
