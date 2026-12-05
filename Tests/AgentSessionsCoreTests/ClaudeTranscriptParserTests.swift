import XCTest

@testable import AgentSessionsCore

final class ClaudeTranscriptParserTests: XCTestCase {
    private let path = "/fixture/.claude/projects/-w/S.jsonl"

    /// The documented transcript line, verbatim.
    private let documentedLine = """
        {"type":"assistant","sessionId":"S","cwd":"/w","entrypoint":"cli","timestamp":"2026-11-26T04:30:15.123Z",\
        "isSidechain":false,"requestId":"req_1","message":{"id":"msg_1","model":"claude-opus-5-5","role":"assistant",\
        "content":[{"type":"text","text":"…"}],"usage":{"input_tokens":10,"cache_read_input_tokens":100,\
        "cache_creation_input_tokens":50,"cache_creation":{"ephemeral_5m_input_tokens":20,\
        "ephemeral_1h_input_tokens":30},"output_tokens":7,"output_tokens_details":{"thinking_tokens":3},\
        "speed":"standard","service_tier":"standard"}}}
        """

    func testDocumentedLineNormalizesWithTheCacheWriteSplit() throws {
        let chunk = parseLines(ClaudeTranscriptParser.self, [documentedLine], path: path).chunk
        XCTAssertEqual(chunk.records.count, 1)
        let record = try XCTUnwrap(chunk.records.first)
        XCTAssertEqual(
            record.usage,
            TokenUsage(input: 10, cacheRead: 100, cacheWriteShort: 20, cacheWriteLong: 30, output: 7, reasoning: 3))
        XCTAssertEqual(record.agent, .claude)
        XCTAssertEqual(record.responseKey, "msg:msg_1")
        XCTAssertEqual(record.sessionID, "S")
        XCTAssertEqual(record.provider, "anthropic")
        XCTAssertEqual(record.model, "claude-opus-5-5")
        XCTAssertEqual(record.timestampMs, fixtureBaseMs)
        XCTAssertEqual(record.speed, "standard")
        XCTAssertEqual(record.tier, "standard")
        XCTAssertFalse(record.isSidechain)
        XCTAssertNil(record.subagentID)
        XCTAssertNil(record.reportedCostUSD)
    }

    func testFixtureBuilderMatchesTheDocumentedLine() {
        let built = parseLines(ClaudeTranscriptParser.self, [Fixture.claude()], path: path).chunk
        let documented = parseLines(ClaudeTranscriptParser.self, [documentedLine], path: path).chunk
        XCTAssertEqual(built.records, documented.records)
        XCTAssertEqual(built.patches, documented.patches)
    }

    func testCacheCreationWithoutASplitIsAShortWrite() {
        var usage = Fixture.claudeUsage()
        usage["cache_creation"] = nil
        let record = parseLines(ClaudeTranscriptParser.self, [Fixture.claude(usage: usage)]).chunk.records.first
        XCTAssertEqual(record?.usage.cacheWriteShort, 50)
        XCTAssertEqual(record?.usage.cacheWriteLong, 0)
    }

    func testFallsBackToTheRequestIDAndSkipsLinesWithNeither() {
        let byRequest = parseLines(ClaudeTranscriptParser.self, [Fixture.claude(message: nil)]).chunk
        XCTAssertEqual(byRequest.records.map(\.responseKey), ["req:req_1"])
        let neither = parseLines(ClaudeTranscriptParser.self, [Fixture.claude(message: nil, request: nil)]).chunk
        XCTAssertTrue(neither.records.isEmpty)
    }

    func testSkipsSyntheticAndNonAssistantLines() {
        let lines = [
            Fixture.claude(message: "msg_synthetic", model: "<synthetic>"),
            Fixture.json([
                "type": "user", "sessionId": "S",
                "message": ["role": "user", "content": "say \"assistant\"", "usage": Fixture.claudeUsage()],
            ]),
            Fixture.json([
                "type": "assistant", "sessionId": "S", "message": ["id": "msg_x", "model": "claude-opus-5-5"],
            ]),
            Fixture.claudeUser(text: "a prompt"),
            #"not json "assistant" "usage""#,
        ]
        let chunk = parseLines(ClaudeTranscriptParser.self, lines).chunk
        XCTAssertTrue(chunk.records.isEmpty)
        XCTAssertTrue(chunk.patches.isEmpty)
    }

    func testDescribesEachSessionOnceAndReportsItsLatestModel() throws {
        let lines = [
            Fixture.claude(message: "msg_1", at: fixtureBaseMs, text: "part one"),
            Fixture.claude(message: "msg_1", at: fixtureBaseMs + 5, text: "part two"),
            Fixture.claude(message: "msg_2", model: "claude-sonnet-5-5", at: fixtureBaseMs + 10),
        ]
        let chunk = parseLines(ClaudeTranscriptParser.self, lines, path: path).chunk
        XCTAssertEqual(chunk.records.map(\.responseKey), ["msg:msg_1", "msg:msg_1", "msg:msg_2"])
        XCTAssertEqual(chunk.patches.count, 2)
        let description = try XCTUnwrap(chunk.patches.first)
        XCTAssertEqual(description.agent, .claude)
        XCTAssertEqual(description.sessionID, "S")
        XCTAssertEqual(description.cwd, "/w")
        XCTAssertEqual(description.origin, "cli")
        XCTAssertEqual(description.transcriptPath, path)
        XCTAssertEqual(description.startedMs, fixtureBaseMs)
        XCTAssertEqual(description.stateSource, "log")
        XCTAssertNil(description.surface)
        XCTAssertNil(description.state)
        XCTAssertNil(description.host)
        XCTAssertEqual(chunk.patches.last?.model, "claude-sonnet-5-5")
    }

    func testDesktopAndSDKEntrypointsSetTheSurface() {
        func surface(_ entrypoint: String) -> Surface? {
            parseLines(ClaudeTranscriptParser.self, [Fixture.claude(entrypoint: entrypoint)]).chunk.patches.first?
                .surface
        }
        XCTAssertEqual(surface("claude-desktop"), .claudeDesktop)
        XCTAssertEqual(surface("sdk-cli"), .headless)
        XCTAssertNil(surface("cli"))
    }

    func testSubagentLineCountsTowardTheParentSession() throws {
        let line = Fixture.claude(session: "parent", message: "msg_sub", subagent: "a1")
        let chunk = parseLines(
            ClaudeTranscriptParser.self, [line], path: "/fixture/.claude/projects/-w/parent/subagents/agent-a1.jsonl"
        ).chunk
        let record = try XCTUnwrap(chunk.records.first)
        XCTAssertEqual(record.sessionID, "parent")
        XCTAssertTrue(record.isSidechain)
        XCTAssertEqual(record.subagentID, "a1")
        // A subagent file neither names the parent's transcript nor sets its model.
        XCTAssertEqual(chunk.patches.count, 1)
        XCTAssertNil(chunk.patches.first?.transcriptPath)
        XCTAssertNil(chunk.patches.first?.model)
    }

    func testKeepsNoContextBetweenScans() {
        XCTAssertNil(parseLines(ClaudeTranscriptParser.self, [Fixture.claude()]).context)
    }
}
