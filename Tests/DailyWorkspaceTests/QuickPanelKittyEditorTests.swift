import XCTest

@testable import DailyWorkspace

final class QuickPanelKittyEditorTests: XCTestCase {
    private static let ls = """
        [{"tabs": [
          {"windows": [{"id": 3, "session_name": "obsidian", "user_vars": {"IS_VIM": "true"}}]},
          {"windows": [
            {"id": 17, "session_name": "daily", "user_vars": {}, "foreground_processes": [{"cmdline": ["zsh"]}]},
            {"id": 18, "session_name": "daily", "user_vars": {},
             "foreground_processes": [{"cmdline": ["/opt/homebrew/bin/nvim", "note.md"]}]}
          ]}
        ]}]
        """

    func testFindsTheDailySessionsNeovimWindow() {
        XCTAssertEqual(QuickPanelKittyEditor.editorWindow(in: Self.ls, session: "daily"), 18)
        XCTAssertEqual(QuickPanelKittyEditor.editorWindow(in: Self.ls, session: "obsidian"), 3)
        XCTAssertNil(QuickPanelKittyEditor.editorWindow(in: Self.ls, session: "missing"))
        XCTAssertNil(QuickPanelKittyEditor.editorWindow(in: "not json", session: "daily"))
    }

    func testDropCommandEscapesForVimThenKitty() {
        XCTAssertEqual(QuickPanelKittyEditor.dropCommand("/v/a b.md"), #"\x1b:drop /v/a\\ b.md\r"#)
        XCTAssertEqual(QuickPanelKittyEditor.dropCommand("/v/100%#.md"), ##"\x1b:drop /v/100\\%\\#.md\r"##)
    }

    func testOpenSwitchesSessionThenFocusesAndSendsDrop() async throws {
        let calls = Calls()
        let editor = QuickPanelKittyEditor(
            dotfiles: URL(fileURLWithPath: "/dots"),
            run: { url, arguments in
                await calls.add(([url.lastPathComponent] + arguments).joined(separator: " "))
                if url.lastPathComponent == "549-kittyMainSocket.sh" { return "/tmp/kitty-1\n" }
                return arguments.last == "ls" ? Self.ls : ""
            }, pause: {})
        try await editor.open("/vault/250-daily/today.md")
        let log = await calls.all
        XCTAssertEqual(
            log,
            [
                "549-kittyMainSocket.sh", "550-skhdSession.sh daily", "kitty @ --to unix:/tmp/kitty-1 ls",
                "kitty @ --to unix:/tmp/kitty-1 focus-window --match id:18",
                #"kitty @ --to unix:/tmp/kitty-1 send-text --match id:18 \x1b:drop /vault/250-daily/today.md\r"#,
            ])
    }

    func testNoEditorWindowIsReportedWithoutTyping() async {
        let calls = Calls()
        let editor = QuickPanelKittyEditor(
            dotfiles: URL(fileURLWithPath: "/dots"),
            run: { url, arguments in
                await calls.add(arguments.joined(separator: " "))
                return url.lastPathComponent == "549-kittyMainSocket.sh" ? "/tmp/kitty-1" : "[]"
            }, pause: {})
        do {
            try await editor.open("/vault/x.md")
            XCTFail("Expected noEditor")
        } catch {
            XCTAssertEqual(error as? QuickPanelKittyEditor.Failure, .noEditor("daily"))
        }
        let sent = await calls.all.contains { $0.contains("send-text") }
        XCTAssertFalse(sent)
    }
}

private actor Calls {
    var all: [String] = []
    func add(_ call: String) { all.append(call) }
}
