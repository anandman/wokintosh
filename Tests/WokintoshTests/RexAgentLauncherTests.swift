import Foundation
import XCTest
@testable import Wokintosh

final class RexAgentLauncherTests: XCTestCase {
    private let session = "session:9F37388E-CE6D-4597-8B1E-C1A15249FF75"
    private let block = "block:D502C278-F8AD-4279-AA97-D5A02E45CFD1"
    private let window = "window:3BC1E1B0-0F39-4CBD-910E-027241F22A79"
    private let mac = "client:1F7FD6AE-D1AE-4E9B-AF76-633F688FAC71"
    private let phone = "client:F3FC0A42-CC8F-4D8A-9ED7-28B6171F8B98"

    func testRexRoutesOnlyTheSelectedMacAndExactLivePane() throws {
        let base = ["--autostart=false", "--timeout=1s", "-S", "ssh://dev@example"]
        var calls: [[String]] = []
        try RexAgentLauncher.navigate(.init(sessionID: session, blockID: block, foregroundPID: 42),
                                      destination: "dev@example", clientLabel: "Mac") { arguments in
            XCTAssertEqual(Array(arguments.prefix(base.count)), base)
            calls.append(Array(arguments.dropFirst(base.count)))
            return try fixture(calls.last!, pid: 42)
        }
        XCTAssertEqual(calls.suffix(2), [
            ["-C", mac, "do", "session.select", "session_id=" + session, "window_id=" + window],
            ["api", "call", "-s", session, "session.focus_block", "block_id=" + block]
        ])
    }

    func testReusedPaneCannotTriggerAClientAction() {
        var calls: [[String]] = []
        XCTAssertThrowsError(try RexAgentLauncher.navigate(.init(sessionID: session, blockID: block, foregroundPID: 42),
                                                             destination: nil, clientLabel: "Mac") { arguments in
            calls.append(Array(arguments.dropFirst(2)))
            return try fixture(calls.last!, pid: 43)
        })
        XCTAssertEqual(calls.count, 3)
        XCTAssertFalse(calls.contains { $0.first == "-C" || $0.first == "api" })
    }

    private func fixture(_ arguments: [String], pid: Int) throws -> Data {
        switch arguments.first {
        case "client":
            return try JSONSerialization.data(withJSONObject: [
                "clients": [
                    ["client_id": mac, "info": ["kind": "app", "platform": "macos", "label": "Mac"]],
                    ["client_id": phone, "info": ["kind": "app", "platform": "ios", "label": "Mac"]]
                ]
            ])
        case "block" where arguments.contains("ls"):
            return try JSONSerialization.data(withJSONObject: ["blocks": [["block_id": block, "window_id": window]]])
        case "block":
            return try JSONSerialization.data(withJSONObject: ["foreground": ["pid": pid]])
        default:
            return Data()
        }
    }
}
