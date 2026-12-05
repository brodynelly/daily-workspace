import XCTest

@testable import AgentSessionsCore

final class CodexRolloutParserTests: XCTestCase {
    private let path = "/fixture/.codex/sessions/2026/11/26/rollout-S.jsonl"
    private let usage = Fixture.codexUsage(input: 1000, cached: 600, cacheWrite: 100, output: 50, reasoning: 20)

    func testUsageRecordSplitsCachedInputAndKeepsReasoningInsideOutput() throws {
        let lines = [
            Fixture.codexMeta(),
            Fixture.codexTurn("t1", model: "gpt-6.1-sol"),
            Fixture.codexRecord(response: "r1", turn: "t1", usage: usage, at: fixtureBaseMs + 1000),
            Fixture.codexTokenCount(total: usage, at: fixtureBaseMs + 1001),
        ]
        let chunk = parseLines(CodexRolloutParser.self, lines, path: path).chunk
        // The token_count after a record repeats its totals and is not counted again.
        XCTAssertEqual(chunk.records.count, 1)
        let record = try XCTUnwrap(chunk.records.first)
        XCTAssertEqual(
            record.usage, TokenUsage(input: 300, cacheRead: 600, cacheWriteShort: 100, output: 50, reasoning: 20))
        XCTAssertEqual(record.usage.total, 1050, "equals Codex's total_tokens")
        XCTAssertEqual(record.agent, .codex)
        XCTAssertEqual(record.responseKey, "resp:r1")
        XCTAssertEqual(record.model, "gpt-6.1-sol")
        XCTAssertEqual(record.provider, "openai")
        XCTAssertEqual(record.sessionID, "S")
        XCTAssertEqual(record.timestampMs, fixtureBaseMs + 1000)
        XCTAssertFalse(record.isSidechain)
        XCTAssertNil(record.subagentID)
    }

    func testRateLimitsComeFromTokenCount() {
        let chunk = parseLines(
            CodexRolloutParser.self, [Fixture.codexMeta(), Fixture.codexTokenCount(total: nil, at: fixtureBaseMs + 7)]
        ).chunk
        XCTAssertTrue(chunk.records.isEmpty)
        XCTAssertEqual(
            chunk.rateLimits,
            [
                RateLimitSnapshot(
                    agent: .codex, limitID: "codex", window: "primary", observedMs: fixtureBaseMs + 7,
                    usedFraction: 0.125, windowMinutes: 300, resetsAtMs: 1_795_700_000_000, plan: "pro")
            ])
    }

    func testSessionMetaDescribesTheSession() throws {
        let lines = [Fixture.codexMeta(), Fixture.codexTurn("t1", model: "gpt-6.1-sol")]
        let chunk = parseLines(CodexRolloutParser.self, lines, path: path).chunk
        XCTAssertEqual(chunk.patches.count, 2)
        let meta = try XCTUnwrap(chunk.patches.first)
        XCTAssertEqual(meta.agent, .codex)
        XCTAssertEqual(meta.sessionID, "S")
        XCTAssertEqual(meta.cwd, "/w")
        XCTAssertEqual(meta.origin, "codex-tui")
        XCTAssertEqual(meta.startedMs, fixtureBaseMs)
        XCTAssertEqual(meta.transcriptPath, path)
        XCTAssertEqual(meta.stateSource, "log")
        XCTAssertNil(meta.surface)
        XCTAssertNil(meta.state)
        XCTAssertEqual(chunk.patches.last?.model, "gpt-6.1-sol")
    }

    func testDesktopOriginatorSetsTheSurface() {
        let chunk = parseLines(CodexRolloutParser.self, [Fixture.codexMeta(originator: "Codex Desktop")]).chunk
        XCTAssertEqual(chunk.patches.first?.surface, .codexDesktop)
        XCTAssertEqual(chunk.patches.first?.origin, "Codex Desktop")
    }

    func testSubThreadUsageIsASidechainAndDoesNotDescribeTheSession() throws {
        let lines = [
            Fixture.codexMeta(session: "S", thread: "T2"),
            Fixture.codexTurn("t1", model: "gpt-6.1-sol"),
            Fixture.codexRecord(response: "r9", turn: "t1", session: "S", thread: "T2", usage: usage),
        ]
        let chunk = parseLines(CodexRolloutParser.self, lines, path: path).chunk
        let record = try XCTUnwrap(chunk.records.first)
        XCTAssertEqual(record.sessionID, "S")
        XCTAssertTrue(record.isSidechain)
        XCTAssertEqual(record.subagentID, "T2")
        XCTAssertTrue(chunk.patches.allSatisfy { $0.cwd == nil && $0.transcriptPath == nil })
        XCTAssertEqual(chunk.patches.compactMap(\.model), [], "a sub-thread's model is its own, not the session's")
    }

    func testSubThreadModelSurvivesTheSavedContext() {
        let head = parseLines(
            CodexRolloutParser.self,
            [Fixture.codexMeta(session: "S", thread: "T2"), Fixture.codexTurn("t1", model: "gpt-6.1-terra")])
        let tail = parseLines(
            CodexRolloutParser.self,
            [Fixture.codexRecord(response: "r9", turn: "t1", session: "S", thread: "T2", usage: usage)],
            context: head.context)
        XCTAssertEqual(tail.chunk.records.first?.model, "gpt-6.1-terra")
        XCTAssertEqual(tail.chunk.patches.compactMap(\.model), [])
    }

    func testEachRecordUsesItsOwnTurnsModel() {
        let lines = [
            Fixture.codexMeta(),
            Fixture.codexTurn("t1", model: "gpt-6.1-sol"),
            Fixture.codexTurn("t2", model: "gpt-6.2-astra"),
            Fixture.codexRecord(response: "r1", turn: "t1", usage: usage),
            Fixture.codexRecord(response: "r2", turn: "t2", usage: usage),
            Fixture.codexRecord(response: "r3", turn: "unknown-turn", usage: usage),
        ]
        let chunk = parseLines(CodexRolloutParser.self, lines).chunk
        XCTAssertEqual(chunk.records.map(\.model), ["gpt-6.1-sol", "gpt-6.2-astra", "gpt-6.2-astra"])
    }

    func testLegacyTokenCountsOfASubThreadAreKeptApartFromTheParent() {
        let total = Fixture.codexUsage(input: 100, cached: 40, output: 10, reasoning: 4)
        let parent = parseLines(
            CodexRolloutParser.self,
            [Fixture.codexMeta(), Fixture.codexTokenCount(total: total, at: fixtureBaseMs + 1)]
        ).chunk
        let child = parseLines(
            CodexRolloutParser.self,
            [Fixture.codexMeta(thread: "T2"), Fixture.codexTokenCount(total: total, at: fixtureBaseMs + 1)]
        ).chunk
        XCTAssertEqual(parent.records.map(\.responseKey), ["tc:S:110"])
        XCTAssertEqual(child.records.map(\.responseKey), ["tc:S:T2:110"])
        XCTAssertEqual(parent.records.first?.isSidechain, false)
        XCTAssertEqual(child.records.first?.isSidechain, true)
        XCTAssertEqual(child.records.first?.subagentID, "T2")
    }

    func testLegacyTokenCountsBecomeDeltasOfTheRunningTotal() {
        let first = Fixture.codexUsage(input: 100, cached: 40, output: 10, reasoning: 4)
        let second = Fixture.codexUsage(input: 250, cached: 100, output: 30, reasoning: 10)
        let lines = [
            Fixture.codexMeta(),
            Fixture.codexTurn("t1", model: "gpt-5.5"),
            Fixture.codexTokenCount(total: first, at: fixtureBaseMs + 1),
            Fixture.codexTokenCount(total: first, at: fixtureBaseMs + 2),
            Fixture.codexTokenCount(total: second, at: fixtureBaseMs + 3),
        ]
        let chunk = parseLines(CodexRolloutParser.self, lines).chunk
        XCTAssertEqual(chunk.records.map(\.responseKey), ["tc:S:110", "tc:S:280"])
        XCTAssertEqual(
            chunk.records.map(\.usage),
            [
                TokenUsage(input: 60, cacheRead: 40, output: 10, reasoning: 4),
                TokenUsage(input: 90, cacheRead: 60, output: 20, reasoning: 6),
            ])
        XCTAssertEqual(chunk.records.map(\.model), ["gpt-5.5", "gpt-5.5"])
        XCTAssertEqual(chunk.records.map(\.timestampMs), [fixtureBaseMs + 1, fixtureBaseMs + 3])
        XCTAssertEqual(totalUsage(chunk.records), TokenUsage(input: 150, cacheRead: 100, output: 30, reasoning: 10))
        XCTAssertEqual(chunk.rateLimits.count, 3)
    }

    func testLegacyDeltasContinueFromTheSavedContext() {
        let first = Fixture.codexUsage(input: 100, cached: 40, output: 10, reasoning: 4)
        let second = Fixture.codexUsage(input: 250, cached: 100, output: 30, reasoning: 10)
        let head = parseLines(
            CodexRolloutParser.self,
            [Fixture.codexMeta(), Fixture.codexTurn("t1", model: "gpt-5.5"), Fixture.codexTokenCount(total: first)])
        let tail = parseLines(CodexRolloutParser.self, [Fixture.codexTokenCount(total: second)], context: head.context)
        XCTAssertEqual(
            tail.chunk.records.map(\.usage), [TokenUsage(input: 90, cacheRead: 60, output: 20, reasoning: 6)])
        XCTAssertEqual(tail.chunk.records.first?.sessionID, "S")
        XCTAssertEqual(tail.chunk.records.first?.model, "gpt-5.5")
        XCTAssertEqual(tail.chunk.records.first?.responseKey, "tc:S:280")
    }

    func testTokenCountAfterARecordIsNeverCountedInALaterScan() {
        let bigger = Fixture.codexUsage(input: 5000, cached: 100, output: 500, reasoning: 0)
        let head = parseLines(
            CodexRolloutParser.self,
            [
                Fixture.codexMeta(), Fixture.codexTurn("t1", model: "gpt-6.1-sol"),
                Fixture.codexRecord(response: "r1", turn: "t1", usage: usage), Fixture.codexTokenCount(total: usage),
            ])
        let tail = parseLines(CodexRolloutParser.self, [Fixture.codexTokenCount(total: bigger)], context: head.context)
        XCTAssertTrue(tail.chunk.records.isEmpty)
        XCTAssertEqual(tail.chunk.rateLimits.count, 1)
    }
}
