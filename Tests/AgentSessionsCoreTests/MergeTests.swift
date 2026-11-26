import XCTest

@testable import AgentSessionsCore

/// `SessionMerger`'s decision table, with fixed processes and a fixed `now`.
final class MergeTests: XCTestCase {
    private let now: Int64 = 1_795_667_415_000
    private let processes = FakeProcesses([
        fakeProcess(4242, parent: 50, start: 5_000_000, name: "claude"),
        fakeProcess(500, parent: 50, start: 6_000_000, name: "codex"),
        fakeProcess(600, parent: 1, start: 7_000_000, name: "opencode"),
    ])

    private func entry(
        pid: Int32 = 4242, session: String = "S", status: String? = "busy", waitingFor: String? = nil,
        start: Int64? = 5_000_000, updatedMs: Int64? = nil, entrypoint: String = "cli"
    ) -> ClaudeRegistryEntry {
        ClaudeRegistryEntry(
            pid: pid, sessionID: session, cwd: "/w", entrypoint: entrypoint, kind: "interactive", status: status,
            waitingFor: waitingFor, processStartMicros: start, statusUpdatedMs: updatedMs ?? now - 10_000,
            updatedMs: updatedMs ?? now - 10_000, name: "fix the build")
    }

    private func stored(
        _ agent: AgentKind = .codex, _ id: String = "C", source: String = "hook", state: SessionState = .idle,
        stateAtMs: Int64? = nil, updatedMs: Int64? = nil
    ) -> StoredSession {
        var session = StoredSession(agent: agent, sessionID: id, state: state, updatedMs: updatedMs ?? now - 60_000)
        session.stateSource = source
        session.stateAtMicros = (stateAtMs ?? now - 60_000) * 1000
        return session
    }

    private func hosted(
        _ session: StoredSession, pid: Int32, start: Int64, cardinality: HostCardinality = .one
    ) -> StoredSession {
        var session = session
        session.hostKey = "\(pid):\(start)"
        session.hostPID = pid
        session.hostStartMicros = start
        session.hostCardinality = cardinality
        return session
    }

    private func merge(
        stored: [StoredSession] = [], registry: [ClaudeRegistryEntry] = [], terminals: [TerminalWindow] = []
    ) -> [MergedSession] {
        SessionMerger(now: now).merge(stored: stored, registry: registry, terminals: terminals, processes: processes)
    }

    func testRegistryStatusBecomesTheLiveState() throws {
        XCTAssertEqual(merge(registry: [entry(status: "busy")]).map(\.state), [.running])
        XCTAssertEqual(merge(registry: [entry(status: "idle")]).map(\.state), [.idle])
        XCTAssertNil(merge(registry: [entry(status: "idle")]).first?.reason)
        let waiting = try XCTUnwrap(merge(registry: [entry(status: "busy", waitingFor: "permission")]).first)
        XCTAssertEqual(waiting.state, .attention)
        XCTAssertEqual(waiting.reason, "permission")
        XCTAssertEqual(waiting.stateSource, "registry")
        XCTAssertEqual(waiting.pid, 4242)
        XCTAssertEqual(waiting.title, "fix the build")
        XCTAssertEqual(waiting.cwd, "/w")
        XCTAssertEqual(waiting.lastActivityMs, now - 10_000)
    }

    func testRegistryEntryWhoseProcessIsGoneOrReusedIsEnded() {
        XCTAssertEqual(merge(registry: [entry(pid: 9999)]).map(\.state), [.ended])
        XCTAssertEqual(merge(registry: [entry(start: 5_000_000 + 1_500_000)]).map(\.state), [.ended], "pid reused")
        XCTAssertEqual(merge(registry: [entry(start: 5_000_000 - 1_000_001)]).map(\.state), [.ended])
        XCTAssertEqual(merge(registry: [entry(start: 5_000_000 + 900_000)]).map(\.state), [.running], "clock jitter")
        XCTAssertEqual(merge(registry: [entry(start: nil)]).map(\.state), [.running], "no start: the pid decides")
        XCTAssertEqual(merge(registry: [entry(pid: 9999, start: nil)]).map(\.state), [.ended])
    }

    func testNewerHookOverridesTheRegistryButAnOlderOneDoesNot() throws {
        var hook = stored(.claude, "S", source: "hook", state: .attention, stateAtMs: now - 5_000)
        hook.reason = "permission"
        let registry = [entry(status: "busy", updatedMs: now - 10_000)]
        let merged = merge(stored: [hook], registry: registry)
        XCTAssertEqual(merged.count, 1, "the registry and the stored row are one session")
        let session = try XCTUnwrap(merged.first)
        XCTAssertEqual(session.state, .attention)
        XCTAssertEqual(session.reason, "permission")
        XCTAssertEqual(session.stateSource, "hook")

        hook.stateAtMicros = (now - 20_000) * 1000
        XCTAssertEqual(merge(stored: [hook], registry: registry).map(\.state), [.running])

        var log = hook
        log.stateSource = "log"
        log.stateAtMicros = now * 1000
        XCTAssertEqual(merge(stored: [log], registry: registry).map(\.state), [.running], "logs never override")

        hook.stateAtMicros = (now - 5_000) * 1000
        XCTAssertEqual(merge(stored: [hook], registry: [entry(pid: 9999)]).map(\.state), [.ended], "a dead pid wins")
    }

    func testReportedRunningWithNoNewsForHalfAnHourIsStale() {
        let quiet = stored(state: .running, stateAtMs: now - 31 * 60_000, updatedMs: now - 31 * 60_000)
        XCTAssertEqual(merge(stored: [quiet]).map(\.state), [.stale])
        XCTAssertEqual(merge(stored: [hosted(quiet, pid: 500, start: 6_000_000)]).map(\.state), [.stale])
        let recent = stored(state: .running, stateAtMs: now - 29 * 60_000, updatedMs: now - 29 * 60_000)
        XCTAssertEqual(merge(stored: [recent]).map(\.state), [.running])
        let idle = stored(state: .idle, stateAtMs: now - 60 * 60_000, updatedMs: now - 60 * 60_000)
        XCTAssertEqual(merge(stored: [idle]).map(\.state), [.idle], "idle never goes stale")
    }

    func testDeadOrExitedHostEndsTheSession() {
        XCTAssertEqual(merge(stored: [hosted(stored(state: .running), pid: 777, start: 1)]).map(\.state), [.ended])
        XCTAssertEqual(merge(stored: [hosted(stored(state: .idle), pid: 500, start: 1)]).map(\.state), [.ended])
        var exited = hosted(stored(state: .idle), pid: 500, start: 6_000_000)
        exited.hostExitedMs = now - 1_000
        XCTAssertEqual(merge(stored: [exited]).map(\.state), [.ended])
        XCTAssertEqual(merge(stored: [hosted(stored(state: .idle), pid: 500, start: 6_000_000)]).map(\.state), [.idle])
    }

    func testSharedHostNeverClaimsAPidOrAnUnambiguousWindow() throws {
        var session = hosted(
            stored(.opencode, "O", source: "adapter", state: .running), pid: 600, start: 7_000_000, cardinality: .many)
        session.location = ["KITTY_WINDOW_ID": "7"]
        let window = TerminalWindow(surface: .kitty, windowID: 99, foregroundPIDs: [600])
        let merged = try XCTUnwrap(merge(stored: [session], terminals: [window]).first)
        XCTAssertEqual(merged.state, .running)
        XCTAssertNil(merged.pid)
        XCTAssertTrue(merged.location.ambiguous)
        XCTAssertNotEqual(merged.location.kittyWindowID, 99, "the server's window is not the session's")

        session.location = [:]
        let unplaced = try XCTUnwrap(merge(stored: [session], terminals: [window]).first)
        XCTAssertNil(unplaced.pid)
        XCTAssertNil(unplaced.location.kittyWindowID)
    }

    func testLogOnlySessionIsInactiveUntilTwoHoursPass() {
        let recent = stored(.pi, "P", source: "log", state: .unknown, stateAtMs: 0, updatedMs: now - 2 * 3_600_000)
        XCTAssertEqual(merge(stored: [recent]).map(\.state), [.inactive])
        let old = stored(.pi, "P", source: "log", state: .unknown, stateAtMs: 0, updatedMs: now - 2 * 3_600_000 - 1)
        XCTAssertEqual(merge(stored: [old]).map(\.state), [])
    }

    func testEndedSessionStaysListedForFifteenMinutes() {
        let fresh = stored(state: .ended, stateAtMs: now - 15 * 60_000, updatedMs: now - 15 * 60_000)
        XCTAssertEqual(merge(stored: [fresh]).map(\.state), [.ended])
        let old = stored(state: .ended, stateAtMs: now - 16 * 60_000, updatedMs: now - 16 * 60_000)
        XCTAssertEqual(merge(stored: [old]).map(\.state), [])
        XCTAssertEqual(merge(registry: [entry(pid: 9999, updatedMs: now - 16 * 60_000)]).map(\.state), [])
    }

    func testKittyWindowIsFoundByForegroundPid() throws {
        let terminals = [
            TerminalWindow(surface: .kitty, windowID: 3, foregroundPIDs: [1]),
            TerminalWindow(surface: .kitty, windowID: 42, foregroundPIDs: [499, 500]),
            TerminalWindow(surface: .kitty, windowID: 8, foregroundPIDs: [4242]),
        ]
        let session = hosted(stored(state: .idle), pid: 500, start: 6_000_000)
        let merged = try XCTUnwrap(merge(stored: [session], terminals: terminals).first)
        XCTAssertEqual(merged.location.kittyWindowID, 42)
        XCTAssertEqual(merged.surface, .kitty)
        XCTAssertEqual(merged.pid, 500)
        XCTAssertFalse(merged.location.ambiguous)

        let claude = try XCTUnwrap(merge(registry: [entry()], terminals: terminals).first)
        XCTAssertEqual(claude.location.kittyWindowID, 8)
        XCTAssertEqual(claude.surface, .kitty)
    }

    func testSurfaceFallsBackToTheCapturedLocation() {
        XCTAssertEqual(merge(registry: [entry()]).first?.surface, .terminal, "a CLI outside Kitty")
        XCTAssertEqual(merge(registry: [entry(entrypoint: "claude-desktop")]).first?.surface, .claudeDesktop)
        let cases: [String: Surface] = [
            "REX_BLOCK": .rex, "KITTY_WINDOW_ID": .kitty, "TMUX_PANE": .tmux, "__CFBundleIdentifier": .codexDesktop,
        ]
        let values = [
            "REX_BLOCK": "b1", "KITTY_WINDOW_ID": "5", "TMUX_PANE": "%1", "__CFBundleIdentifier": "com.openai.codex",
        ]
        for (name, surface) in cases {
            var session = hosted(stored(state: .idle), pid: 500, start: 6_000_000)
            session.location = [name: values[name] ?? ""]
            XCTAssertEqual(merge(stored: [session]).first?.surface, surface, name)
        }
        var known = stored(state: .idle)
        known.surface = .codexDesktop
        known.location = ["KITTY_WINDOW_ID": "5"]
        XCTAssertEqual(merge(stored: [known]).first?.surface, .codexDesktop, "a stored surface is kept")
    }

    func testSessionsAreOrderedByStateThenRecency() {
        let sessions = [
            stored(.codex, "idle", state: .idle, stateAtMs: now - 1_000, updatedMs: now - 1_000),
            stored(.codex, "ended", state: .ended, stateAtMs: now - 1_000, updatedMs: now - 1_000),
            stored(.codex, "running-old", state: .running, stateAtMs: now - 5_000, updatedMs: now - 5_000),
            stored(.codex, "running-new", state: .running, stateAtMs: now - 1_000, updatedMs: now - 1_000),
            stored(.pi, "log", source: "log", state: .unknown, stateAtMs: 0, updatedMs: now - 1_000),
            stored(.codex, "stale", state: .running, stateAtMs: now - 40 * 60_000, updatedMs: now - 40 * 60_000),
        ]
        let merged = merge(stored: sessions, registry: [entry(waitingFor: "question")])
        XCTAssertEqual(merged.map(\.sessionID), ["S", "running-new", "running-old", "idle", "stale", "log", "ended"])
        XCTAssertEqual(merged.map(\.state), [.attention, .running, .running, .idle, .stale, .inactive, .ended])
    }
}
