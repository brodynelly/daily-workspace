import XCTest

@testable import AgentSessionsCore

/// Regressions for the two gaps the first test pass found: OpenCode paging on a shared `time_updated`,
/// and an unbounded spool when the store can never be opened.
final class PagingAndSpoolLimitTests: XCTestCase {
    private var workspace: TempWorkspace!

    override func setUpWithError() throws { workspace = try TempWorkspace() }

    override func tearDown() { workspace = nil }

    func testOpenCodePagesPastMoreRowsThanTheLimitSharingOneTimestamp() throws {
        let openCode = try OpenCodeFixture(at: workspace.paths.openCodeDatabase)
        try openCode.session("ses", directory: "/w", created: 1_795_667_000_000)
        let stamp: Int64 = 1_795_667_200_000
        for index in 0..<7 {
            try openCode.message(
                "m\(index)", session: "ses", created: stamp, updated: stamp, data: OpenCodeFixture.assistant())
        }
        let reader = OpenCodeDatabaseReader(path: workspace.paths.openCodeDatabase.path)
        var cursor = OpenCodeDatabaseReader.Cursor(time: 0)
        var seen: [String] = []
        for _ in 0..<10 {
            let (chunk, next) = try reader.read(after: cursor, limit: 3)
            guard !chunk.records.isEmpty else { break }
            seen += chunk.records.map(\.responseKey)
            cursor = next
        }
        XCTAssertEqual(seen, (0..<7).map { "msg:m\($0)" })
    }

    func testOpenCodeCursorTextRoundTripsAndAcceptsBareNumbers() {
        let cursor = OpenCodeDatabaseReader.Cursor(time: 42, id: "msg:with:colons")
        XCTAssertEqual(OpenCodeDatabaseReader.Cursor(text: cursor.text), cursor)
        XCTAssertEqual(OpenCodeDatabaseReader.Cursor(text: "1795667200000"), .init(time: 1_795_667_200_000))
        XCTAssertEqual(OpenCodeDatabaseReader.Cursor(text: nil), .init(time: 0))
    }

    func testOpenCodeScanTwiceInsertsNothingTheSecondTime() throws {
        let openCode = try OpenCodeFixture(at: workspace.paths.openCodeDatabase)
        try openCode.session("ses", directory: "/w", created: 1_795_667_000_000)
        try openCode.message(
            "m1", session: "ses", created: 1_795_667_200_000, updated: 1_795_667_200_500,
            data: OpenCodeFixture.assistant())
        let scanner = LogScanner(store: try workspace.store(), paths: workspace.paths)
        XCTAssertEqual(scanner.scan(agents: [.opencode]).inserted, 1)
        XCTAssertEqual(scanner.scan(agents: [.opencode]).inserted, 0)
    }

    func testSpoolKeepsOnlyTheNewestEventsWhenTheStoreStaysUnavailable() throws {
        let spool = workspace.paths.spool
        for index in 0..<(Spool.maxFiles + 25) {
            var patch = SessionPatch(
                agent: .claude, sessionID: "S", stateSource: "hook", stateAtMicros: Int64(index))
            patch.state = .running
            XCTAssertTrue(
                Spool.write(
                    IngestOutcome(
                        patch: patch, event: "Stop", channel: "hook", adapterVersion: nil, catchUpTranscript: nil),
                    to: spool))
        }
        XCTAssertEqual(Spool.count(spool), Spool.maxFiles)
        let store = try workspace.store()
        XCTAssertEqual(Spool.drain(spool, into: store, nowMs: 1), Spool.maxFiles)
        let session = try XCTUnwrap(try workspace.reader().sessions(updatedSince: 0).first)
        XCTAssertEqual(session.stateAtMicros, Int64(Spool.maxFiles + 24), "the newest event survives")
    }
}
