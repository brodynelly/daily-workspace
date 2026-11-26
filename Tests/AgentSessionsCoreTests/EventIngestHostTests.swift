import XCTest

@testable import AgentSessionsCore

/// Which process hosts a session, and which parts of its environment are kept to find its window.
final class EventIngestHostTests: XCTestCase {
    private let processes = FakeProcesses([
        fakeProcess(300, parent: 200, name: "zsh"),
        fakeProcess(200, parent: 100, name: "bash"),
        fakeProcess(100, parent: 50, start: 9_000_000, name: "codex"),
        fakeProcess(50, parent: 1, name: "kitty"),
        fakeProcess(400, parent: 1, start: 7_000_000, name: "codex"),
        fakeProcess(510, parent: 1, name: "sh"),
        fakeProcess(600, parent: 1, start: 6_000_000, name: "opencode"),
        fakeProcess(700, parent: 50, start: 8_000_000, name: "pi"),
        fakeProcess(4242, parent: 4000, start: 5_000_000, name: "claude"),
    ])
    private let variables = [
        "KITTY_WINDOW_ID": "12", "TERM_PROGRAM": "kitty", "ANTHROPIC_API_KEY": "sk-ant-secret", "PATH": "/usr/bin",
    ]
    private let keptLocation = ["KITTY_WINDOW_ID": "12", "TERM_PROGRAM": "kitty"]

    private func hookPatch(
        _ agent: AgentKind, parentPID: Int32, registry: [ClaudeRegistryEntry] = []
    ) -> SessionPatch? {
        let input = Data(Fixture.json(["session_id": "S", "hook_event_name": "UserPromptSubmit"]).utf8)
        let environment = ingestEnvironment(
            variables: variables, parentPID: parentPID, processes: processes, registry: registry)
        return EventIngest.hook(agent: agent, input: input, environment: environment)?.patch
    }

    private func adapterPatch(_ agent: String, pid: Int) -> SessionPatch? {
        let input = Data(
            Fixture.json(["v": 1, "agent": agent, "event": "agent_start", "session_id": "A", "pid": pid]).utf8)
        return EventIngest.adapter(
            input: input, environment: ingestEnvironment(variables: variables, processes: processes))?.patch
    }

    func testHostSkipsShellParents() throws {
        let patch = try XCTUnwrap(hookPatch(.codex, parentPID: 300))
        XCTAssertEqual(
            patch.host, HostIdentity(pid: 100, startMicros: 9_000_000, cardinality: .one, executable: "codex"))
        XCTAssertEqual(patch.location, keptLocation)
        XCTAssertNil(patch.surface)
    }

    func testLaunchdChildHostsManySessionsAndCapturesNoLocation() throws {
        let patch = try XCTUnwrap(hookPatch(.codex, parentPID: 400))
        XCTAssertEqual(
            patch.host, HostIdentity(pid: 400, startMicros: 7_000_000, cardinality: .many, executable: "codex"))
        XCTAssertNil(patch.location, "a shared server's environment says nothing about the session's window")
    }

    func testBrokenOrShellOnlyChainLeavesTheHostUnset() throws {
        for parent: Int32 in [999, 510, 1, 0] {
            let patch = try XCTUnwrap(hookPatch(.codex, parentPID: parent))
            XCTAssertNil(patch.host, "parent \(parent)")
            XCTAssertNil(patch.location, "parent \(parent)")
        }
    }

    func testClaudeHostComesFromItsRegistryEntry() throws {
        let entry = ClaudeRegistryEntry(pid: 4242, sessionID: "S", entrypoint: "claude-desktop", status: "busy")
        let patch = try XCTUnwrap(hookPatch(.claude, parentPID: 300, registry: [entry]))
        XCTAssertEqual(patch.host, HostIdentity(pid: 4242, startMicros: 5_000_000, cardinality: .one))
        XCTAssertEqual(patch.surface, .claudeDesktop)
        XCTAssertEqual(patch.location, keptLocation)

        let cli = ClaudeRegistryEntry(pid: 4242, sessionID: "S", entrypoint: "cli", status: "busy")
        XCTAssertNil(try XCTUnwrap(hookPatch(.claude, parentPID: 300, registry: [cli])).surface)
    }

    func testClaudeWithoutALiveRegistryEntryFallsBackToTheProcessChain() throws {
        let otherSession = ClaudeRegistryEntry(pid: 4242, sessionID: "T", entrypoint: "claude-desktop")
        let deadProcess = ClaudeRegistryEntry(pid: 31337, sessionID: "S", entrypoint: "claude-desktop")
        for registry in [[otherSession], [deadProcess], []] {
            let patch = try XCTUnwrap(hookPatch(.claude, parentPID: 300, registry: registry))
            XCTAssertEqual(patch.host?.pid, 100)
            XCTAssertNil(patch.surface)
        }
    }

    func testCodexHookNeverConsultsTheClaudeRegistry() throws {
        let entry = ClaudeRegistryEntry(pid: 4242, sessionID: "S", entrypoint: "claude-desktop")
        let patch = try XCTUnwrap(hookPatch(.codex, parentPID: 300, registry: [entry]))
        XCTAssertEqual(patch.host?.pid, 100)
    }

    func testAdapterHostCardinalityFollowsTheAgent() throws {
        let openCode = try XCTUnwrap(adapterPatch("opencode", pid: 600))
        XCTAssertEqual(openCode.host?.cardinality, .many)
        XCTAssertEqual(openCode.host?.startMicros, 6_000_000)
        XCTAssertNil(openCode.location)

        let pi = try XCTUnwrap(adapterPatch("pi", pid: 700))
        XCTAssertEqual(pi.host, HostIdentity(pid: 700, startMicros: 8_000_000, cardinality: .one, executable: "pi"))
        XCTAssertEqual(pi.location, keptLocation)

        for pid in [1, 0, -5, 999, Int(Int32.max) + 1] {
            let patch = try XCTUnwrap(adapterPatch("pi", pid: pid), "pid \(pid)")
            XCTAssertNil(patch.host, "pid \(pid)")
            XCTAssertNil(patch.location, "pid \(pid)")
        }
    }

    func testLocationAllowlistDropsUnknownVariablesAndMalformedValues() {
        let captured = EventIngest.capturedLocation([
            "KITTY_WINDOW_ID": "12", "KITTY_PID": "12a", "TMUX_PANE": "%3", "REX_BLOCK": "blk:1_a-b.c",
            "REX_SESSION": "has space", "TERM_PROGRAM": "iTerm.app", "__CFBundleIdentifier": "com.googlecode.iterm2",
            "ANTHROPIC_API_KEY": "sk-ant-123", "OPENAI_API_KEY": "sk-123", "PATH": "/usr/bin",
            "KITTY_LISTEN_ON": "unix:/tmp/kitty", "HOME": "/Users/someone",
        ])
        XCTAssertEqual(
            captured,
            [
                "KITTY_WINDOW_ID": "12", "TMUX_PANE": "%3", "REX_BLOCK": "blk:1_a-b.c", "TERM_PROGRAM": "iTerm.app",
                "__CFBundleIdentifier": "com.googlecode.iterm2",
            ])
        let rejected = [
            ["KITTY_WINDOW_ID": String(repeating: "1", count: 129)], ["KITTY_WINDOW_ID": ""],
            ["KITTY_WINDOW_ID": "\u{FF11}\u{FF12}"], ["TERM_PROGRAM": "kitty\n"], ["TMUX_PANE": "%3;rm"],
            ["__CFBundleIdentifier": "com.example/../x"], ["REX_BLOCK": "blk\u{0}1"], [:],
        ]
        for variables in rejected {
            XCTAssertNil(EventIngest.capturedLocation(variables), "\(variables)")
        }
        XCTAssertEqual(
            EventIngest.capturedLocation(["KITTY_WINDOW_ID": String(repeating: "1", count: 128)])?.count, 1)
    }
}
