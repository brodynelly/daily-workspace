import XCTest

@testable import AgentSessionsCore

final class SpoolTests: XCTestCase {
    private var workspace: TempWorkspace!
    private var spool: URL { workspace.paths.spool }

    override func setUpWithError() throws { workspace = try TempWorkspace() }

    override func tearDown() { workspace = nil }

    private func outcome(session: String = "S", state: SessionState = .running) -> IngestOutcome {
        var patch = SessionPatch(agent: .claude, sessionID: session, stateSource: "hook", stateAtMicros: 1_000)
        patch.state = state
        patch.nativeState = "UserPromptSubmit"
        patch.cwd = "/w"
        return IngestOutcome(
            patch: patch, event: "UserPromptSubmit", channel: "hook", adapterVersion: nil, catchUpTranscript: nil)
    }

    private func names() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: spool.path).sorted()
    }

    func testWrittenOutcomeIsAppliedAndRemovedByDrain() throws {
        XCTAssertTrue(Spool.write(outcome(), to: spool))
        XCTAssertEqual(Spool.count(spool), 1)
        let name = try XCTUnwrap(try names().first)
        let attributes = try FileManager.default.attributesOfItem(atPath: spool.appendingPathComponent(name).path)
        XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o600)

        XCTAssertEqual(Spool.drain(spool, into: try workspace.store(), nowMs: fixtureBaseMs), 1)
        XCTAssertEqual(Spool.count(spool), 0)
        XCTAssertEqual(try names(), [])

        let reader = try workspace.reader()
        let session = try XCTUnwrap(try reader.session(.claude, "S"))
        XCTAssertEqual(session.state, .running)
        XCTAssertEqual(session.nativeState, "UserPromptSubmit")
        XCTAssertEqual(session.cwd, "/w")
        XCTAssertEqual(session.updatedMs, fixtureBaseMs)
        let beat = try XCTUnwrap(try reader.heartbeats().first)
        XCTAssertEqual(beat.agent, .claude)
        XCTAssertEqual(beat.channel, "hook")
        XCTAssertEqual(beat.lastEvent, "UserPromptSubmit")
        XCTAssertEqual(beat.eventsTotal, 1)
    }

    func testSpooledOutcomeRoundTripsUnchanged() throws {
        var original = outcome()
        original.patch.host = HostIdentity(pid: 4242, startMicros: 5_000_000, cardinality: .one, executable: "claude")
        original.patch.location = ["KITTY_WINDOW_ID": "12"]
        original.catchUpTranscript = "/w/t.jsonl"
        XCTAssertTrue(Spool.write(original, to: spool))
        let data = try Data(contentsOf: spool.appendingPathComponent(try XCTUnwrap(try names().first)))
        XCTAssertEqual(try JSONDecoder().decode(IngestOutcome.self, from: data), original)
    }

    func testCorruptAndOversizedFilesAreDroppedWithoutBlockingLaterOnes() throws {
        try FileManager.default.createDirectory(at: spool, withIntermediateDirectories: true)
        try Data("{not json".utf8).write(to: spool.appendingPathComponent("0000-corrupt.json"))
        try Data(repeating: 0x20, count: 70 * 1024).write(to: spool.appendingPathComponent("0001-huge.json"))
        try Data("{}".utf8).write(to: spool.appendingPathComponent("0002-empty.json"))
        XCTAssertTrue(Spool.write(outcome(session: "A"), to: spool))
        XCTAssertTrue(Spool.write(outcome(session: "B", state: .idle), to: spool))
        try Data("not a spool entry".utf8).write(to: spool.appendingPathComponent("notes.txt"))
        XCTAssertEqual(Spool.count(spool), 5)

        XCTAssertEqual(Spool.drain(spool, into: try workspace.store(), nowMs: fixtureBaseMs), 2)
        XCTAssertEqual(try names(), ["notes.txt"], "only non-spool files are left behind")
        let reader = try workspace.reader()
        XCTAssertEqual(try reader.session(.claude, "A")?.state, .running)
        XCTAssertEqual(try reader.session(.claude, "B")?.state, .idle)
    }

    func testQueuedResolutionEndsOnlyASessionStillInAttention() throws {
        let store = try workspace.store()
        try store.apply(outcome(session: "A", state: .idle).patch, nowMs: fixtureBaseMs)
        var waiting = outcome(session: "B", state: .attention).patch
        waiting.reason = "permission"
        try store.apply(waiting, nowMs: fixtureBaseMs)
        let idle = try XCTUnwrap(try workspace.reader().session(.claude, "A"))
        for session in ["A", "B"] {
            var resolution = outcome(session: session)
            resolution.patch.stateAtMicros = 2_000
            resolution.patch.nativeState = "PostToolUse:Bash"
            resolution.patch.cwd = "/elsewhere"
            resolution.event = "PostToolUse"
            resolution.resolvesAttentionOnly = true
            XCTAssertTrue(Spool.write(resolution, to: spool))
        }

        XCTAssertEqual(Spool.drain(spool, into: store, nowMs: fixtureBaseMs + 1), 2)
        XCTAssertEqual(try workspace.reader().session(.claude, "A"), idle, "nothing to end, nothing written")
        let resumed = try XCTUnwrap(try workspace.reader().session(.claude, "B"))
        XCTAssertEqual(resumed.state, .running)
        XCTAssertNil(resumed.reason)
        XCTAssertEqual(resumed.cwd, "/elsewhere")
        XCTAssertEqual(try workspace.reader().heartbeats().first?.eventsTotal, 1, "only B's resolution counted")
    }

    func testStorageErrorKeepsTheOnlyCopyForTheNextWriter() throws {
        XCTAssertTrue(Spool.write(outcome(session: "A"), to: spool))
        XCTAssertTrue(Spool.write(outcome(session: "B"), to: spool))
        let store = try workspace.store()
        // A storage error that is not "busy" (as a full disk is): every write fails with SQLITE_READONLY.
        try store.database.execute("PRAGMA query_only = ON")
        XCTAssertEqual(Spool.drain(spool, into: store, nowMs: fixtureBaseMs), 0)
        XCTAssertEqual(Spool.count(spool), 2, "nothing is removed before it is stored")

        try store.database.execute("PRAGMA query_only = OFF")
        XCTAssertEqual(Spool.drain(spool, into: store, nowMs: fixtureBaseMs), 2)
        XCTAssertEqual(Spool.count(spool), 0)
        XCTAssertEqual(try workspace.reader().session(.claude, "A")?.state, .running)
        XCTAssertEqual(try workspace.reader().session(.claude, "B")?.state, .running)
    }

    func testWriteFailsQuietlyWhenTheSpoolCannotBeCreated() throws {
        let blocker = workspace.root.appendingPathComponent("blocker")
        try Data().write(to: blocker)
        XCTAssertFalse(Spool.write(outcome(), to: blocker.appendingPathComponent("spool")))
    }

    func testDrainingAMissingSpoolDoesNothing() throws {
        XCTAssertEqual(Spool.drain(spool, into: try workspace.store(), nowMs: fixtureBaseMs), 0)
        XCTAssertEqual(Spool.count(spool), 0)
    }
}
