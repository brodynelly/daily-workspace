import Darwin
import XCTest

@testable import AgentSessionsCore

/// Schema migration and the reader's refusal cases.
final class StoreSchemaTests: XCTestCase {
    private var workspace: TempWorkspace!

    override func setUpWithError() throws { workspace = try TempWorkspace() }

    override func tearDown() { workspace = nil }

    private func strings(_ database: SQLiteConnection, _ sql: String) throws -> [String] {
        let statement = try database.prepare(sql)
        var values: [String] = []
        while try statement.step() { values.append(statement.text(0) ?? "") }
        return values
    }

    /// Creates an empty database file stamped with `version`, then closes it.
    private func stampDatabase(userVersion version: Int) throws {
        try FileManager.default.createDirectory(at: workspace.paths.stateDirectory, withIntermediateDirectories: true)
        let database = try SQLiteConnection(path: workspace.paths.database.path, readOnly: false)
        try database.execute("PRAGMA user_version = \(version)")
    }

    func testMigrationCreatesTheCurrentSchemaAndIsIdempotent() throws {
        let current = AgentStore.schemaVersion
        let store = try workspace.store()
        XCTAssertEqual(store.database.userVersion, current)
        XCTAssertEqual(current, 2)
        let tables = try strings(store.database, "SELECT name FROM sqlite_master WHERE type = 'table' ORDER BY name")
        XCTAssertEqual(
            tables, ["db_cursor", "heartbeat", "host", "log_file", "meta", "rate_limit", "session", "usage_event"])
        XCTAssertEqual(
            try strings(store.database, "SELECT key || '=' || value FROM meta ORDER BY key"),
            ["min_reader=1", "schema_version=\(current)"])
        XCTAssertTrue(
            try strings(store.database, "SELECT name FROM pragma_table_info('session')").contains("context_window"))

        try AgentStoreSchema.migrate(store.database)
        let reopened = try workspace.store()
        XCTAssertEqual(reopened.database.userVersion, current)
        XCTAssertEqual(
            try strings(reopened.database, "SELECT name FROM sqlite_master WHERE type = 'table' ORDER BY name"), tables)
        XCTAssertEqual(try workspace.reader().schemaVersion, current)
    }

    func testNewDatabaseAndStateDirectoryArePrivate() throws {
        _ = try workspace.store()
        let file = try FileManager.default.attributesOfItem(atPath: workspace.paths.database.path)
        let folder = try FileManager.default.attributesOfItem(atPath: workspace.paths.stateDirectory.path)
        XCTAssertEqual((file[.posixPermissions] as? NSNumber)?.intValue, 0o600)
        XCTAssertEqual((folder[.posixPermissions] as? NSNumber)?.intValue, 0o700)
    }

    func testDatabaseFromANewerAgentctlIsRefusedAndKept() throws {
        let newer = AgentStore.schemaVersion + 1
        try stampDatabase(userVersion: newer)
        XCTAssertThrowsError(try AgentStore(paths: workspace.paths)) { error in
            XCTAssertEqual(
                error as? AgentStoreSchemaError, .newerSchema(found: newer, supported: AgentStore.schemaVersion))
        }
        let database = try SQLiteConnection(path: workspace.paths.database.path, readOnly: true)
        XCTAssertEqual(database.userVersion, newer)
        XCTAssertEqual(try strings(database, "SELECT name FROM sqlite_master WHERE type = 'table'"), [])
    }

    func testReaderReportsAMissingDatabaseAsUninitialized() {
        XCTAssertThrowsError(try workspace.reader()) { error in
            XCTAssertEqual(error as? AgentStoreReadError, .uninitialized)
        }
    }

    func testReaderRefusesAGroupWritableDatabase() throws {
        _ = try workspace.store()
        XCTAssertEqual(chmod(workspace.paths.database.path, 0o620), 0)
        XCTAssertThrowsError(try workspace.reader()) { error in
            guard case .unsafe = error as? AgentStoreReadError else { return XCTFail("expected unsafe, got \(error)") }
        }
        XCTAssertEqual(chmod(workspace.paths.database.path, 0o644), 0)
        XCTAssertNoThrow(try workspace.reader(), "readable by others is fine; writable is not")
    }

    func testReaderRefusesASymlinkedDatabase() throws {
        let elsewhere = workspace.paths(state: "elsewhere")
        _ = try AgentStore(paths: elsewhere)
        try FileManager.default.createDirectory(at: workspace.paths.stateDirectory, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: workspace.paths.database, withDestinationURL: elsewhere.database)
        XCTAssertThrowsError(try workspace.reader()) { error in
            guard case .unsafe = error as? AgentStoreReadError else { return XCTFail("expected unsafe, got \(error)") }
        }
    }

    func testReaderAcceptsANewerSchemaOnlyWhileItsMinimumReaderAllows() throws {
        let newer = AgentStore.schemaVersion + 1
        let store = try workspace.store()
        try store.database.execute("PRAGMA user_version = \(newer)")
        XCTAssertEqual(try workspace.reader().schemaVersion, newer)
        try store.database.execute("UPDATE meta SET value = '\(newer)' WHERE key = 'min_reader'")
        XCTAssertThrowsError(try workspace.reader()) { error in
            guard case .unsupported = error as? AgentStoreReadError else {
                return XCTFail("expected unsupported, got \(error)")
            }
        }
    }
}

/// How session patches, usage commits and rate limits land in the store.
final class StoreTests: XCTestCase {
    private var workspace: TempWorkspace!
    private var store: AgentStore!
    private let logPath = "/fixture/.claude/projects/-w/S.jsonl"

    override func setUpWithError() throws {
        workspace = try TempWorkspace()
        store = try workspace.store()
    }

    override func tearDown() {
        store = nil
        workspace = nil
    }

    private func stored(_ id: String = "S") throws -> StoredSession {
        try XCTUnwrap(try workspace.reader().session(.claude, id))
    }

    private func hookPatch(
        at micros: Int64, _ state: SessionState?, native: String? = nil, reason: String? = nil
    ) -> SessionPatch {
        var patch = SessionPatch(agent: .claude, sessionID: "S", stateSource: "hook", stateAtMicros: micros)
        patch.state = state
        patch.nativeState = native
        patch.reason = reason
        return patch
    }

    private func logFile(offset: Int64) -> LogFileState {
        LogFileState(
            agent: .claude, format: ClaudeTranscriptParser.format, path: logPath,
            identity: FileIdentity(device: 1, inode: 2, size: offset, modifiedNanoseconds: 3), offset: offset,
            headHash: "4:abc", parserVersion: ClaudeTranscriptParser.parserVersion, lastScanMs: 0)
    }

    func testOlderStateNeverOverwritesNewer() throws {
        try store.apply(hookPatch(at: 2_000, .running, native: "UserPromptSubmit"), nowMs: fixtureBaseMs)
        try store.apply(hookPatch(at: 1_000, .idle, native: "Stop"), nowMs: fixtureBaseMs + 1)
        var session = try stored()
        XCTAssertEqual(session.state, .running)
        XCTAssertEqual(session.stateAtMicros, 2_000)
        XCTAssertEqual(session.nativeState, "UserPromptSubmit")
        XCTAssertEqual(session.stateSource, "hook")

        try store.apply(hookPatch(at: 3_000, .attention, reason: "permission"), nowMs: fixtureBaseMs + 2)
        session = try stored()
        XCTAssertEqual(session.state, .attention)
        XCTAssertEqual(session.reason, "permission")
        XCTAssertEqual(session.stateAtMicros, 3_000)
    }

    func testPatchWithoutAStateLeavesTheStateAlone() throws {
        try store.apply(hookPatch(at: 2_000, .running, native: "UserPromptSubmit"), nowMs: fixtureBaseMs)
        var notification = hookPatch(at: 9_000, nil, native: "Notification")
        notification.cwd = "/w"
        try store.apply(notification, nowMs: fixtureBaseMs + 1)
        let session = try stored()
        XCTAssertEqual(session.state, .running)
        XCTAssertEqual(session.nativeState, "UserPromptSubmit")
        XCTAssertEqual(session.stateAtMicros, 2_000)
        XCTAssertEqual(session.cwd, "/w")
    }

    func testNewerSessionStartReopensAnEndedSession() throws {
        var end = hookPatch(at: 1_000, .ended, native: "SessionEnd")
        end.endReason = "logout"
        try store.apply(end, nowMs: fixtureBaseMs)
        var session = try stored()
        XCTAssertEqual(session.state, .ended)
        XCTAssertEqual(session.endedMs, fixtureBaseMs)
        XCTAssertEqual(session.endReason, "logout")

        try store.apply(hookPatch(at: 2_000, .idle, native: "SessionStart:resume"), nowMs: fixtureBaseMs + 10)
        session = try stored()
        XCTAssertEqual(session.state, .idle)
        XCTAssertNil(session.endedMs)
        XCTAssertNil(session.endReason)

        // A late, older SessionEnd cannot end it again.
        try store.apply(end, nowMs: fixtureBaseMs + 20)
        XCTAssertEqual(try stored().state, .idle)
    }

    func testLogPatchesNeverMoveActivityToTheScanTime() throws {
        let scanTime = fixtureBaseMs + 86_400_000
        var describe = SessionPatch(agent: .claude, sessionID: "S", stateSource: "log", stateAtMicros: 0)
        describe.cwd = "/w"
        describe.startedMs = fixtureBaseMs
        try store.apply(describe, nowMs: scanTime)
        XCTAssertEqual(try stored().updatedMs, fixtureBaseMs, "a log-only session starts at its own start time")

        var chunk = LogChunk()
        chunk.patches = [describe]
        chunk.records = [
            usageRecord("msg:1", at: fixtureBaseMs + 5_000), usageRecord("msg:2", at: fixtureBaseMs + 9_000),
        ]
        XCTAssertEqual(try store.commit(chunk, file: logFile(offset: 100), expectedOffset: nil, nowMs: scanTime), 2)
        XCTAssertEqual(try stored().updatedMs, fixtureBaseMs + 9_000)

        var model = SessionPatch(agent: .claude, sessionID: "S", stateSource: "log", stateAtMicros: 0)
        model.model = "claude-opus-5-5"
        var older = LogChunk()
        older.patches = [model]
        older.records = [usageRecord("msg:0", at: fixtureBaseMs + 1_000)]
        XCTAssertEqual(try store.commit(older, file: logFile(offset: 200), expectedOffset: 100, nowMs: scanTime + 1), 1)
        let session = try stored()
        XCTAssertEqual(session.updatedMs, fixtureBaseMs + 9_000, "an older response never moves activity back")
        XCTAssertEqual(session.model, "claude-opus-5-5")
        XCTAssertEqual(session.state, .unknown)

        // A hook is live activity: its time counts.
        try store.apply(hookPatch(at: 5, .running), nowMs: scanTime + 2)
        XCTAssertEqual(try stored().updatedMs, scanTime + 2)
    }

    func testCommitWithAStaleOffsetWritesNothing() throws {
        var first = LogChunk()
        first.records = [usageRecord("msg:1")]
        XCTAssertEqual(
            try store.commit(first, file: logFile(offset: 100), expectedOffset: nil, nowMs: fixtureBaseMs), 1)

        var second = LogChunk()
        second.records = [usageRecord("msg:2", session: "other")]
        var patch = SessionPatch(agent: .claude, sessionID: "other", stateSource: "log", stateAtMicros: 0)
        patch.cwd = "/x"
        second.patches = [patch]
        second.rateLimits = [
            RateLimitSnapshot(
                agent: .codex, limitID: "codex", window: "primary", observedMs: 1, usedFraction: 0.5,
                windowMinutes: 300,
                resetsAtMs: nil, plan: nil)
        ]
        for stale in [nil, 50] as [Int64?] {
            XCTAssertNil(
                try store.commit(second, file: logFile(offset: 200), expectedOffset: stale, nowMs: fixtureBaseMs))
        }
        let reader = try workspace.reader()
        XCTAssertEqual(try reader.usage(fromMs: 0).map(\.responseKey), ["msg:1"])
        XCTAssertNil(try reader.session(.claude, "other"))
        XCTAssertEqual(try reader.rateLimits(), [])
        XCTAssertEqual(try store.logFile(path: logPath)?.offset, 100)

        XCTAssertEqual(
            try store.commit(second, file: logFile(offset: 200), expectedOffset: 100, nowMs: fixtureBaseMs), 1)
        XCTAssertEqual(try store.logFile(path: logPath)?.offset, 200)
        XCTAssertEqual(try workspace.reader().session(.claude, "other")?.cwd, "/x")
    }

    func testDuplicateUsageIsIgnoredUnlessReplacing() throws {
        XCTAssertEqual(try store.insertUsage([usageRecord("k", usage: TokenUsage(output: 1))]), 1)
        XCTAssertEqual(try store.insertUsage([usageRecord("k", usage: TokenUsage(output: 9))]), 0)
        XCTAssertEqual(try workspace.reader().usage(fromMs: 0).map(\.usage.output), [1])
        XCTAssertEqual(try store.insertUsage([usageRecord("k", usage: TokenUsage(output: 9))], replace: true), 1)
        XCTAssertEqual(try workspace.reader().usage(fromMs: 0).map(\.usage.output), [9])
    }

    func testOlderRateLimitObservationDoesNotOverwriteANewerOne() throws {
        func limit(observed: Int64, used: Double) -> RateLimitSnapshot {
            RateLimitSnapshot(
                agent: .codex, limitID: "codex", window: "primary", observedMs: observed, usedFraction: used,
                windowMinutes: 300, resetsAtMs: 1_795_700_000_000, plan: "pro")
        }
        try store.upsertRateLimit(limit(observed: 2_000, used: 0.5))
        try store.upsertRateLimit(limit(observed: 1_000, used: 0.1))
        XCTAssertEqual(try workspace.reader().rateLimits(), [limit(observed: 2_000, used: 0.5)])
        try store.upsertRateLimit(limit(observed: 3_000, used: 0.7))
        XCTAssertEqual(try workspace.reader().rateLimits(), [limit(observed: 3_000, used: 0.7)])
    }

    func testHostIsJoinedOntoItsSessionAndMarkedExited() throws {
        var patch = hookPatch(at: 1, .idle)
        patch.host = HostIdentity(pid: 4242, startMicros: 5_000_000, cardinality: .one, executable: "claude")
        try store.apply(patch, nowMs: fixtureBaseMs)
        var session = try stored()
        XCTAssertEqual(session.hostKey, "4242:5000000")
        XCTAssertEqual(session.hostPID, 4242)
        XCTAssertEqual(session.hostStartMicros, 5_000_000)
        XCTAssertEqual(session.hostCardinality, .one)
        XCTAssertNil(session.hostExitedMs)
        try store.markHostExited("4242:5000000", nowMs: fixtureBaseMs + 7)
        session = try stored()
        XCTAssertEqual(session.hostExitedMs, fixtureBaseMs + 7)
    }
}
