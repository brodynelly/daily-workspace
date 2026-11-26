import XCTest

@testable import AgentSessionsCore

final class PiSessionParserTests: XCTestCase {
    private let path = "/fixture/.pi/agent/sessions/P.jsonl"

    /// The documented session header and message lines, verbatim.
    private let documented = [
        #"{"type":"session","id":"P","cwd":"/w","timestamp":"2026-11-26T04:30:15.123Z"}"#,
        #"{"type":"message","id":"e1","timestamp":"2026-11-26T04:30:15.123Z","message":{"role":"assistant","#
            + #""provider":"openai","model":"gpt-6.1-sol","responseId":"r1","usage":{"input":5,"output":9,"#
            + #""cacheRead":100,"cacheWrite":0,"reasoning":4,"totalTokens":114,"cost":{"total":0.0012}}}}"#,
    ]

    func testPiAssistantMessageUsage() throws {
        let chunk = parseLines(PiSessionParser.self, documented, path: path).chunk
        XCTAssertEqual(chunk.records.count, 1)
        let record = try XCTUnwrap(chunk.records.first)
        XCTAssertEqual(record.agent, .pi)
        XCTAssertEqual(record.responseKey, "resp:r1")
        XCTAssertEqual(record.sessionID, "P")
        XCTAssertEqual(record.provider, "openai")
        XCTAssertEqual(record.model, "gpt-6.1-sol")
        XCTAssertEqual(record.timestampMs, fixtureBaseMs)
        XCTAssertEqual(record.usage, TokenUsage(input: 5, cacheRead: 100, output: 9, reasoning: 4))
        XCTAssertEqual(record.usage.total, 114, "equals Pi's totalTokens")
        XCTAssertEqual(record.reportedCostUSD ?? 0, 0.0012, accuracy: 1e-12)
        XCTAssertFalse(record.isSidechain)
    }

    func testFixtureBuilderMatchesTheDocumentedLines() {
        let built = parseLines(PiSessionParser.self, [Fixture.piHeader(), Fixture.piMessage()], path: path).chunk
        let reference = parseLines(PiSessionParser.self, documented, path: path).chunk
        // JSONSerialization writes 0.0012 as 0.0012000000000000001, so cost is compared with a tolerance.
        func withoutCost(_ records: [UsageRecord]) -> [UsageRecord] {
            records.map {
                var record = $0
                record.reportedCostUSD = nil
                return record
            }
        }
        XCTAssertEqual(withoutCost(built.records), withoutCost(reference.records))
        XCTAssertEqual(
            built.records.first?.reportedCostUSD ?? 0, reference.records.first?.reportedCostUSD ?? 1, accuracy: 1e-12)
        XCTAssertEqual(built.patches, reference.patches)
    }

    func testHeaderDescribesTheSessionAndFinishReportsTheModel() throws {
        let chunk = parseLines(PiSessionParser.self, documented, path: path).chunk
        XCTAssertEqual(chunk.patches.count, 2)
        let header = try XCTUnwrap(chunk.patches.first)
        XCTAssertEqual(header.agent, .pi)
        XCTAssertEqual(header.sessionID, "P")
        XCTAssertEqual(header.cwd, "/w")
        XCTAssertEqual(header.startedMs, fixtureBaseMs)
        XCTAssertEqual(header.transcriptPath, path)
        XCTAssertEqual(header.stateSource, "log")
        XCTAssertNil(header.state)
        XCTAssertEqual(chunk.patches.last?.model, "gpt-6.1-sol")
    }

    func testEntryIDKeysAMessageWithoutAResponseID() {
        let chunk = parseLines(
            PiSessionParser.self, [Fixture.piHeader(), Fixture.piMessage(entry: "e7", response: nil)]
        )
        .chunk
        XCTAssertEqual(chunk.records.map(\.responseKey), ["entry:P:e7"])
    }

    func testIgnoresUserMessagesAndMessagesBeforeTheHeader() {
        let lines = [
            Fixture.piMessage(entry: "early", response: "r0"),
            Fixture.piHeader(),
            Fixture.piMessage(entry: "u1", response: nil, role: "user"),
            Fixture.json(["type": "message", "id": "e9", "message": ["role": "assistant", "model": "gpt-6.1-sol"]]),
        ]
        XCTAssertTrue(parseLines(PiSessionParser.self, lines).chunk.records.isEmpty)
    }

    func testContextCarriesTheSessionIntoTheNextScan() {
        let head = parseLines(PiSessionParser.self, [Fixture.piHeader(session: "P2")])
        let tail = parseLines(PiSessionParser.self, [Fixture.piMessage()], context: head.context)
        XCTAssertEqual(tail.chunk.records.first?.sessionID, "P2")
        XCTAssertEqual(tail.chunk.patches.map(\.model), ["gpt-6.1-sol"])
    }

    func testOmpReadsReasoningTokensAndModelUsageSideCalls() throws {
        let lines = [
            Fixture.piHeader(),
            Fixture.piMessage(usage: Fixture.piUsage(reasoning: 6, reasoningKey: "reasoningTokens")),
            Fixture.ompModelUsage(),
        ]
        let chunk = parseLines(OmpSessionParser.self, lines, path: "/fixture/.omp/agent/sessions/P.jsonl").chunk
        XCTAssertEqual(chunk.records.map(\.agent), [.omp, .omp])
        XCTAssertEqual(chunk.records.first?.usage, TokenUsage(input: 5, cacheRead: 100, output: 9, reasoning: 6))
        XCTAssertEqual(chunk.records.first?.isSidechain, false)

        let side = try XCTUnwrap(chunk.records.last)
        XCTAssertEqual(side.responseKey, "entry:P:m1")
        XCTAssertEqual(side.sessionID, "P")
        XCTAssertTrue(side.isSidechain)
        XCTAssertEqual(side.subagentID, "purpose:title")
        XCTAssertEqual(side.provider, "x")
        XCTAssertEqual(side.model, "y")
        XCTAssertEqual(side.usage, TokenUsage(input: 5, cacheRead: 100, output: 9, reasoning: 4))
        XCTAssertNil(side.reportedCostUSD)

        XCTAssertEqual(chunk.patches.map(\.agent), [.omp, .omp])
        XCTAssertEqual(chunk.patches.last?.model, "gpt-6.1-sol", "a side call does not change the session's model")
    }

    func testReasoningNeverExceedsOutput() {
        let usage = Fixture.piUsage(output: 3, reasoning: 8)
        let record = parseLines(PiSessionParser.self, [Fixture.piHeader(), Fixture.piMessage(usage: usage)]).chunk
            .records.first
        XCTAssertEqual(record?.usage.output, 3)
        XCTAssertEqual(record?.usage.reasoning, 3)
    }
}
