import XCTest

@testable import AgentSessionsCore

final class SessionStatisticsTests: XCTestCase {
    private let start: Int64 = 1_795_667_200_000

    private func record(
        _ key: String, at offsetMs: Int64, usage: TokenUsage, model: String = "claude-opus-5-5",
        sidechain: String? = nil, reported: Double? = nil
    ) -> UsageRecord {
        var record = usageRecord(key, at: start + offsetMs, model: model, usage: usage, reported: reported)
        record.isSidechain = sidechain != nil
        record.subagentID = sidechain
        return record
    }

    func testEmptySessionHasNoRatesAndNoTimeline() {
        let statistics = SessionStatistics.build([], contextWindow: nil, model: nil)
        XCTAssertEqual(statistics.totals.responses, 0)
        XCTAssertNil(statistics.cacheHitRate)
        XCTAssertNil(statistics.contextFraction)
        XCTAssertNil(statistics.averageTokensPerResponse)
        XCTAssertNil(statistics.outputPerActiveMinute)
        XCTAssertTrue(statistics.timeline.isEmpty)
        XCTAssertEqual(statistics.wallMs, 0)
    }

    func testActiveTimeCountsOnlyGapsUpToFiveMinutes() {
        let usage = TokenUsage(input: 1, output: 1)
        let statistics = SessionStatistics.build(
            [
                record("a", at: 0, usage: usage), record("b", at: 120_000, usage: usage),
                record("c", at: 120_000 + 3_600_000, usage: usage), record("d", at: 120_000 + 3_660_000, usage: usage),
            ], contextWindow: nil, model: nil)
        XCTAssertEqual(statistics.activeMs, 120_000 + 60_000, "the hour-long idle gap isn't work")
        XCTAssertEqual(statistics.wallMs, 3_780_000)
    }

    func testContextUsesTheNewestMainThreadPromptAndThePublishedWindow() {
        let statistics = SessionStatistics.build(
            [
                record("a", at: 0, usage: TokenUsage(input: 10, cacheRead: 400_000, output: 5)),
                record("b", at: 1000, usage: TokenUsage(input: 20, cacheRead: 250_000, output: 5)),
                record("c", at: 2000, usage: TokenUsage(input: 900_000, output: 5), sidechain: "agent-1"),
            ], contextWindow: nil, model: nil)
        XCTAssertEqual(statistics.latestPromptTokens, 250_020, "a sub-agent's prompt isn't the session's context")
        XCTAssertEqual(statistics.peakPromptTokens, 400_010)
        XCTAssertEqual(statistics.contextWindow, 1_000_000)
        XCTAssertEqual(statistics.contextFraction ?? 0, 0.25002, accuracy: 1e-9)
        XCTAssertEqual(statistics.largestResponseTokens, 900_005)
    }

    func testRecordedContextWindowWinsAndUnknownModelsHaveNone() {
        let usage = TokenUsage(input: 100, output: 1)
        let codex = [record("a", at: 0, usage: usage, model: "gpt-6.1-sol")]
        XCTAssertEqual(SessionStatistics.build(codex, contextWindow: 272_000, model: nil).contextWindow, 272_000)
        XCTAssertNil(SessionStatistics.build(codex, contextWindow: nil, model: nil).contextWindow)
        XCTAssertEqual(ContextWindows.tokens(for: "anthropic/claude-haiku-4-5-20251001"), 200_000)
    }

    func testCacheHitRateIsCacheReadsOverAllPromptTokens() {
        let statistics = SessionStatistics.build(
            [record("a", at: 0, usage: TokenUsage(input: 10, cacheRead: 80, cacheWriteShort: 10, output: 50))],
            contextWindow: nil, model: nil)
        XCTAssertEqual(statistics.cacheHitRate ?? 0, 0.8, accuracy: 1e-12)
        XCTAssertEqual(statistics.averageTokensPerResponse, 150)
    }

    func testCostsSplitByClassForEstimatesAndStayWholeWhenRecorded() {
        let usage = TokenUsage(
            input: 1_000_000, cacheRead: 1_000_000, cacheWriteShort: 1_000_000, cacheWriteLong: 1_000_000,
            output: 1_000_000)
        let statistics = SessionStatistics.build(
            [
                record("a", at: 0, usage: usage),
                record("b", at: 1, usage: TokenUsage(input: 5), model: "gpt-6.1-sol", reported: 0.5),
            ], contextWindow: nil, model: nil)
        XCTAssertEqual(statistics.costs.input, 4, accuracy: 1e-9)
        XCTAssertEqual(statistics.costs.cacheRead, 0.2, accuracy: 1e-9)
        XCTAssertEqual(statistics.costs.cacheWrite, 5 + 8, accuracy: 1e-9)
        XCTAssertEqual(statistics.costs.output, 20, accuracy: 1e-9)
        XCTAssertEqual(statistics.costs.reportedUnsplit, 0.5, accuracy: 1e-9)
        XCTAssertEqual(statistics.costs.total, statistics.totals.knownUSD, accuracy: 1e-9)
    }

    func testGroupsByModelAndThreadWithTheMainThreadFirst() {
        let small = TokenUsage(input: 1, output: 1)
        let big = TokenUsage(input: 100, output: 100)
        let statistics = SessionStatistics.build(
            [
                record("a", at: 0, usage: small),
                record("b", at: 1, usage: big, model: "claude-haiku-5-5", sidechain: "explorer"),
                record("c", at: 2, usage: small, sidechain: nil),
            ], contextWindow: nil, model: nil)
        XCTAssertEqual(statistics.byThread.map(\.label), ["main", "explorer"])
        XCTAssertEqual(statistics.byThread.first?.totals.responses, 2)
        XCTAssertEqual(statistics.byModel.map(\.label), ["claude-haiku-5-5", "claude-opus-5-5"])
    }

    func testTimelineBucketsCoverTheWholeSessionAndSumToTheTotals() {
        let usage = TokenUsage(input: 10, output: 5)
        let records = (0..<100).map { record("r\($0)", at: Int64($0) * 90_000, usage: usage) }
        let statistics = SessionStatistics.build(records, contextWindow: nil, model: nil, buckets: 24)
        XCTAssertLessThanOrEqual(statistics.timeline.count, 24)
        XCTAssertGreaterThanOrEqual(statistics.bucketMs, 60_000)
        XCTAssertEqual(statistics.timeline.reduce(0) { $0 + $1.tokens }, statistics.totals.tokens.total)
        XCTAssertEqual(statistics.timeline.reduce(0) { $0 + $1.responses }, 100)
        XCTAssertEqual(statistics.timeline.first?.startMs, start)
    }

    func testCodexContextWindowIsRecordedOnTheSession() throws {
        let lines = [
            Fixture.codexMeta(), Fixture.codexTurn("t1", model: "gpt-6.1-sol"),
            Fixture.codex(
                "event_msg",
                ["type": "token_count", "info": ["model_context_window": 272_000, "total_token_usage": NSNull()]]),
        ]
        let (chunk, _) = parseLines(CodexRolloutParser.self, lines)
        XCTAssertEqual(chunk.patches.last?.contextWindow, 272_000)
    }

    func testVersionOneStoreMigratesInPlaceAndKeepsItsRows() throws {
        let workspace = try TempWorkspace()
        let store = try workspace.store()
        try store.insertUsage([usageRecord("msg:1")])
        try store.database.execute("PRAGMA user_version = 1")
        try store.database.execute("ALTER TABLE session DROP COLUMN context_window")
        XCTAssertEqual(try workspace.reader().usage(fromMs: 0).count, 1, "a version-1 store stays readable")
        let migrated = try workspace.store()
        XCTAssertEqual(migrated.database.userVersion, AgentStore.schemaVersion)
        var patch = SessionPatch(agent: .codex, sessionID: "S", stateSource: "log", stateAtMicros: 0)
        patch.contextWindow = 272_000
        try migrated.apply(patch, nowMs: 1)
        XCTAssertEqual(try workspace.reader().session(agent: .codex, sessionID: "S")?.contextWindow, 272_000)
        XCTAssertEqual(try workspace.reader().usage(fromMs: 0).count, 1, "usage survives the migration")
    }
}
