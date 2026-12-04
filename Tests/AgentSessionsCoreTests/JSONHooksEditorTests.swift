import Foundation
import XCTest

@testable import AgentSessionsCore

/// The hooks editor changes only the text it inserts or removes, so a user's settings file keeps its
/// formatting, key order and every other hook.
final class JSONHooksEditorTests: XCTestCase {
    private let editor = JSONHooksEditor(command: "/h/.local/bin/agentctl hook claude")
    private let specs = [
        HookSpec(event: "SessionStart", extra: ["async": .bool(true)]),
        HookSpec(event: "Notification", matcher: "permission_prompt|elicitation_dialog", extra: ["async": .bool(true)]),
    ]

    /// Shaped like the real `~/.claude/settings.json`: other settings around a Rex hook, non-ASCII text.
    private let settings = """
        {
          "permissions": {
            "defaultMode": "auto"
          },
          "hooks": {
            "SessionStart": [
              {
                "hooks": [
                  {
                    "type": "command",
                    "command": "/bin/sh -c 'rex __internal session-start --agent claude 2>/dev/null || true'",
                    "timeout": 5
                  }
                ]
              }
            ]
          },
          "theme": "🌙 \\"night\\"",
          "enabledPlugins": {}
        }

        """

    private func object(_ text: String) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
    }

    private func groups(_ text: String, _ event: String) throws -> [[String: Any]] {
        try XCTUnwrap((object(text)["hooks"] as? [String: Any])?[event] as? [[String: Any]])
    }

    func testInstallAppendsAfterExistingGroupsAndKeepsEveryOtherByte() throws {
        let installed = try editor.install(specs, into: settings)
        let start = try groups(installed, "SessionStart")
        XCTAssertEqual(start.count, 2)
        XCTAssertTrue(String(describing: start[0]).contains("rex __internal"), "Rex keeps group 0")
        XCTAssertEqual(((start[1]["hooks"] as? [[String: Any]])?.first?["command"] as? String), editor.command)
        XCTAssertEqual(((start[1]["hooks"] as? [[String: Any]])?.first?["async"] as? Bool), true)
        XCTAssertEqual(try groups(installed, "Notification").first?["matcher"] as? String, specs[1].matcher)
        // Everything up to the end of Rex's group, and everything after the hooks member, is byte-identical.
        let parts = settings.components(separatedBy: "\n    ]\n  },")
        XCTAssertEqual(parts.count, 2)
        XCTAssertTrue(installed.hasPrefix(parts[0]))
        XCTAssertTrue(installed.hasSuffix("\n    ]\n  }," + parts[1]))
        XCTAssertEqual(try object(installed)["theme"] as? String, "🌙 \"night\"")
    }

    func testInstallIsIdempotentAndUninstallRestoresTheExactBytes() throws {
        let installed = try editor.install(specs, into: settings)
        XCTAssertEqual(try editor.install(specs, into: installed), installed)
        XCTAssertEqual(try editor.uninstall(from: installed), settings)
        XCTAssertEqual(try editor.uninstall(from: settings), settings, "nothing of ours to remove")
    }

    func testFilesWithoutHooksOrWithoutAFileAtAll() throws {
        let fresh = try editor.install(specs, into: nil)
        XCTAssertEqual(try groups(fresh, "SessionStart").count, 1)
        XCTAssertEqual(try editor.uninstall(from: fresh), "{}\n")

        for original in ["{}", "{\n  \"model\": \"opus\"\n}\n", "{\"model\":\"opus\",\"tui\":\"fullscreen\"}"] {
            let installed = try editor.install(specs, into: original)
            XCTAssertEqual(try groups(installed, "Notification").count, 1, original)
            XCTAssertEqual(try editor.uninstall(from: installed), original, original)
        }
    }

    func testEmptyEventArraysAndSharedGroups() throws {
        let original = """
            {"hooks": {"Stop": [], "SessionStart": [{"hooks": [{"type": "command", "command": "other"}]}]}}
            """
        let installed = try editor.install(specs, into: original)
        XCTAssertEqual(try editor.uninstall(from: installed), original)

        // A user moved our entry into their own group: only our entry goes.
        let shared = """
            {"hooks": {"Stop": [{"hooks": [{"command": "mine"}, {"command": "/x/agentctl hook claude"}]}]}}
            """
        let removed = try editor.uninstall(from: shared)
        let stop = try groups(removed, "Stop")
        XCTAssertEqual((stop.first?["hooks"] as? [[String: Any]])?.map { $0["command"] as? String }, ["mine"])
        // The empty `Stop` array that was there before stays.
        XCTAssertEqual(try groups(try editor.uninstall(from: installed), "Stop").count, 0)
    }

    func testRefusesWhatItCannotEditSafely() {
        XCTAssertThrowsError(try editor.install(specs, into: "{ not json")) { error in
            XCTAssertEqual(error as? JSONHooksEditorError, .invalidJSON)
        }
        XCTAssertThrowsError(try editor.install(specs, into: "[]")) { error in
            XCTAssertEqual(error as? JSONHooksEditorError, .notAnObject)
        }
        XCTAssertThrowsError(try editor.install(specs, into: "{\"hooks\": []}")) { error in
            XCTAssertEqual(error as? JSONHooksEditorError, .hooksNotAnObject)
        }
        XCTAssertThrowsError(try editor.install(specs, into: "{\"hooks\": {\"SessionStart\": {}}}")) { error in
            XCTAssertEqual(error as? JSONHooksEditorError, .eventNotAnArray("SessionStart"))
        }
    }
}
