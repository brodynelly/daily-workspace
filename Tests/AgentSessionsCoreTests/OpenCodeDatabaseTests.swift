import XCTest

@testable import AgentSessionsCore

final class OpenCodeDatabaseTests: XCTestCase {
    private var workspace: TempWorkspace!
    private var openCode: OpenCodeFixture!
    private let created: Int64 = 1_795_667_200_000

    override func setUpWithError() throws {
        workspace = try TempWorkspace()
        openCode = try OpenCodeFixture(at: workspace.paths.openCodeDatabase)
        try openCode.session("ses_root", directory: "/w", created: 1_795_667_000_000, title: "secret title")
        try openCode.session("ses_child", directory: "/w/sub", parent: "ses_root", created: 1_795_667_100_000)
    }

    override func tearDown() {
        openCode = nil
        workspace = nil
    }

    private var reader: OpenCodeDatabaseReader { OpenCodeDatabaseReader(path: workspace.paths.openCodeDatabase.path) }

    func testReadsAssistantTokensWithReasoningAddedToOutput() throws {
        try openCode.message(
            "m1", session: "ses_root", created: created, updated: created + 500, data: OpenCodeFixture.assistant())
        try openCode.message(
            "u1", session: "ses_root", type: "user", created: created, updated: created + 600,
            data: Fixture.json(["role": "user", "tokens": ["input": 1]]))
        try openCode.message(
            "m2", session: "ses_root", created: created, updated: created + 700,
            data: Fixture.json(["role": "assistant", "model": ["id": "claude-opus-5-5"]]))

        let (chunk, cursor) = try reader.read(since: 0)
        XCTAssertTrue(chunk.replaceRecords)
        XCTAssertEqual(chunk.records.count, 1, "user rows and rows without tokens are skipped")
        let record = try XCTUnwrap(chunk.records.first)
        XCTAssertEqual(
            record.usage, TokenUsage(input: 10, cacheRead: 100, cacheWriteShort: 7, output: 25, reasoning: 5))
        XCTAssertEqual(record.agent, .opencode)
        XCTAssertEqual(record.responseKey, "msg:m1")
        XCTAssertEqual(record.sessionID, "ses_root")
        XCTAssertEqual(record.provider, "anthropic")
        XCTAssertEqual(record.model, "claude-opus-5-5")
        XCTAssertEqual(record.timestampMs, created)
        XCTAssertEqual(record.reportedCostUSD ?? 0, 0.01, accuracy: 1e-12)
        XCTAssertEqual(cursor, created + 500)
    }

    func testDescribesEachSessionFromItsRow() throws {
        try openCode.message(
            "m1", session: "ses_root", created: created, updated: created, data: OpenCodeFixture.assistant())
        try openCode.message(
            "m2", session: "ses_child", created: created, updated: created, data: OpenCodeFixture.assistant())
        try openCode.message(
            "m3", session: "ses_gone", created: created, updated: created, data: OpenCodeFixture.assistant())
        let patches = try reader.read(since: 0).chunk.patches
        XCTAssertEqual(patches.map(\.sessionID), ["ses_child", "ses_gone", "ses_root"])
        XCTAssertEqual(patches.map(\.cwd), ["/w/sub", nil, "/w"])
        XCTAssertEqual(patches.map(\.parentSessionID), ["ses_root", nil, nil])
        XCTAssertEqual(patches.map(\.startedMs), [1_795_667_100_000, nil, 1_795_667_000_000])
        XCTAssertTrue(patches.allSatisfy { $0.agent == .opencode && $0.stateSource == "log" && $0.state == nil })
    }

    func testCursorSkipsRowsAlreadyRead() throws {
        try openCode.message(
            "m1", session: "ses_root", created: created, updated: created + 5, data: OpenCodeFixture.assistant())
        let first = try reader.read(since: 0)
        XCTAssertEqual(first.chunk.records.count, 1)
        XCTAssertTrue(try reader.read(since: first.cursor + 1).chunk.records.isEmpty)
    }

    func testRescanReplacesAnUpdatedMessageInsteadOfAddingIt() throws {
        try openCode.message(
            "m1", session: "ses_root", created: created, updated: created + 10,
            data: OpenCodeFixture.assistant(output: 20))
        let scanner = LogScanner(store: try workspace.store(), paths: workspace.paths, clock: { fixtureBaseMs })
        let first = scanner.scan(agents: [.opencode])
        XCTAssertEqual(first.errors, [])
        XCTAssertEqual(first.inserted, 1)

        try openCode.message(
            "m1", session: "ses_root", created: created, updated: created + 20,
            data: OpenCodeFixture.assistant(output: 50))
        try openCode.message(
            "m2", session: "ses_root", created: created + 30, updated: created + 30, data: OpenCodeFixture.assistant())
        XCTAssertEqual(scanner.scan(agents: [.opencode]).errors, [])

        let records = try workspace.reader().usage(fromMs: 0).sorted { $0.responseKey < $1.responseKey }
        XCTAssertEqual(records.map(\.responseKey), ["msg:m1", "msg:m2"])
        XCTAssertEqual(records.first?.usage.output, 55)
        XCTAssertEqual(try workspace.store().cursor(OpenCodeDatabaseReader.cursorSource), "\(created + 30):m2")
        let session = try XCTUnwrap(try workspace.reader().session(.opencode, "ses_root"))
        XCTAssertEqual(session.cwd, "/w")
        XCTAssertEqual(session.updatedMs, created + 30, "activity is the newest message, not the scan time")
    }

    func testRescanRevisitsAllMessagesAtThePreviousWatermark() throws {
        let stamp = created + 10
        try openCode.message(
            "m2", session: "ses_root", created: created, updated: stamp, data: OpenCodeFixture.assistant(output: 20))
        let scanner = LogScanner(store: try workspace.store(), paths: workspace.paths)
        XCTAssertEqual(scanner.scan(agents: [.opencode]).inserted, 1)

        try openCode.message(
            "m2", session: "ses_root", created: created, updated: stamp, data: OpenCodeFixture.assistant(output: 50))
        try openCode.message(
            "m1", session: "ses_root", created: created, updated: stamp, data: OpenCodeFixture.assistant(output: 30))
        XCTAssertEqual(scanner.scan(agents: [.opencode]).inserted, 2)
        XCTAssertEqual(scanner.scan(agents: [.opencode]).inserted, 0)
        let records = try workspace.reader().usage(fromMs: 0).sorted { $0.responseKey < $1.responseKey }
        XCTAssertEqual(records.map(\.responseKey), ["msg:m1", "msg:m2"])
        XCTAssertEqual(records.map(\.usage.output), [35, 55])
    }

    func testConcurrentReplayCannotOverwriteTheCommitAtTheSameWatermark() throws {
        let store = try workspace.store()
        let otherStore = try workspace.store()
        let stamp = created + 10
        try openCode.message(
            "m2", session: "ses_root", created: created, updated: stamp, data: OpenCodeFixture.assistant(output: 20))
        let scanner = LogScanner(store: store, paths: workspace.paths)
        XCTAssertEqual(scanner.scan(agents: [.opencode]).inserted, 1)

        let checkpoint = try store.openCodeCheckpoint()
        let older = try reader.read(after: .init(time: stamp))
        try openCode.message(
            "m2", session: "ses_root", created: created, updated: stamp, data: OpenCodeFixture.assistant(output: 50))
        let newer = try reader.read(after: .init(time: stamp))
        let committed = try XCTUnwrap(
            try otherStore.commitOpenCodePage(newer.chunk, endingAt: newer.cursor, expected: checkpoint, nowMs: stamp))
        XCTAssertEqual(committed.checkpoint.position, checkpoint.position)
        XCTAssertNotEqual(committed.checkpoint.revision, checkpoint.revision)
        XCTAssertNil(
            try store.commitOpenCodePage(older.chunk, endingAt: older.cursor, expected: checkpoint, nowMs: stamp))
        XCTAssertEqual(try workspace.reader().usage(fromMs: 0).first?.usage.output, 55)
    }

    func testBoundaryReplayDoesNotMoveAnExistingLegacyWatermarkBackwards() throws {
        let store = try workspace.store()
        let stamp = created + 10
        let watermark = "\(stamp):m2"
        try store.database.prepare("INSERT INTO db_cursor(source, cursor) VALUES (?, ?)")
            .run([.text(OpenCodeDatabaseReader.cursorSource), .text(watermark)])
        let legacy = try store.openCodeCheckpoint()
        XCTAssertNil(legacy.revision)
        try openCode.message(
            "m1", session: "ses_root", created: created, updated: stamp, data: OpenCodeFixture.assistant(output: 20))
        let page = try reader.read(after: .init(time: stamp), limit: 1)

        let committed = try XCTUnwrap(
            try store.commitOpenCodePage(page.chunk, endingAt: page.cursor, expected: legacy, nowMs: stamp))
        XCTAssertEqual(committed.inserted, 1)
        XCTAssertEqual(try store.cursor(OpenCodeDatabaseReader.cursorSource), watermark)
        XCTAssertNotNil(try store.openCodeCheckpoint().revision)
    }

    func testMissingDatabaseIsNotAnError() throws {
        let empty = try TempWorkspace()
        let report = LogScanner(store: try empty.store(), paths: empty.paths).scan(agents: [.opencode])
        XCTAssertEqual(report.errors, [])
        XCTAssertEqual(report.filesSeen, 0)
    }
}
