import Darwin
import XCTest

@testable import AgentSessionsCore

/// `AgentSessionsSnapshot.load`: the store, Claude's registry, liveness and usage read in one pass.
final class SnapshotTests: XCTestCase {
    private var workspace: TempWorkspace!
    private let now: Int64 = 1_795_681_700_000

    override func setUpWithError() throws { workspace = try TempWorkspace() }

    override func tearDown() { workspace = nil }

    private func writeRegistryEntry() throws {
        let entry: [String: Any] = [
            "pid": 4242, "sessionId": "S", "cwd": "/w", "entrypoint": "cli", "status": "busy",
            "procStart": "Thu Nov 26 08:25:29 2026", "statusUpdatedAt": now - 5_000, "updatedAt": now - 5_000,
        ]
        try workspace.write(".claude/sessions/4242.json", lines: [Fixture.json(entry)])
    }

    private var processes: FakeProcesses {
        let start = (Timestamp.milliseconds(iso: "2026-11-26T08:25:29Z") ?? 0) * 1000
        return FakeProcesses([
            fakeProcess(4242, parent: 50, start: start, name: "claude"),
            fakeProcess(500, parent: 50, start: 6_000_000, name: "codex"),
        ])
    }

    func testRegistrySessionsShowEvenWithoutAStore() throws {
        try writeRegistryEntry()
        let snapshot = AgentSessionsSnapshot.load(
            paths: workspace.paths, processes: processes, terminals: nil, now: now)
        XCTAssertEqual(snapshot.storeStatus, .uninitialized)
        XCTAssertEqual(snapshot.sessions.map(\.id), ["claude:S"])
        XCTAssertEqual(snapshot.sessions.first?.state, .running)
        XCTAssertFalse(snapshot.kittyAvailable)
        XCTAssertEqual(snapshot.usage, [:])
        XCTAssertEqual(snapshot.takenMs, now)
    }

    func testEachSessionCarriesItsOwnUsage() throws {
        let store = try workspace.store()
        var patch = SessionPatch(
            agent: .codex, sessionID: "C", stateSource: "hook", stateAtMicros: (now - 1_000) * 1000)
        patch.state = .idle
        patch.host = HostIdentity(pid: 500, startMicros: 6_000_000, cardinality: .one)
        try store.apply(patch, nowMs: now - 1_000)
        try store.insertUsage([
            usageRecord("a", session: "C", at: now - 9_000, agent: .codex, model: "gpt-6.1-sol"),
            usageRecord("b", session: "C", at: now - 8_000, agent: .codex, model: "codex-alias"),
            usageRecord("c", session: "other", at: now - 7_000, agent: .codex, model: "gpt-6.1-sol"),
        ])
        try writeRegistryEntry()
        let window = TerminalWindow(surface: .kitty, windowID: 9, foregroundPIDs: [500])
        let snapshot = AgentSessionsSnapshot.load(
            paths: workspace.paths, processes: processes, terminals: [window], now: now)
        XCTAssertEqual(snapshot.storeStatus, .available)
        XCTAssertTrue(snapshot.kittyAvailable)
        XCTAssertEqual(snapshot.sessions.map(\.id), ["claude:S", "codex:C"])
        XCTAssertEqual(snapshot.sessions.last?.location.kittyWindowID, 9)

        let usage = try XCTUnwrap(snapshot.usage["codex:C"])
        XCTAssertEqual(usage.tokens, TokenUsage(input: 2, output: 2))
        XCTAssertTrue(usage.hasEstimate)
        XCTAssertEqual(usage.unpricedResponses, 1)
        XCTAssertEqual(usage.knownUSD, (2 + 10) / 1e6, accuracy: 1e-12)
        XCTAssertNil(snapshot.usage["claude:S"], "no usage recorded for it")
    }

    func testUnsafeStoreIsReportedAndNotRead() throws {
        _ = try workspace.store()
        XCTAssertEqual(chmod(workspace.paths.database.path, 0o666), 0)
        try writeRegistryEntry()
        let snapshot = AgentSessionsSnapshot.load(
            paths: workspace.paths, processes: processes, terminals: nil, now: now)
        guard case .unsafe = snapshot.storeStatus else { return XCTFail("expected unsafe: \(snapshot.storeStatus)") }
        XCTAssertEqual(snapshot.sessions.map(\.id), ["claude:S"], "the registry still shows Claude")
    }
}
