import XCTest

@testable import DailyCore

/// Luuna agent protocol v1 on the wire: JSONL framing, raw byte spans and server messages, against the shapes in
/// the protocol's tables.
final class LuunaAgentWireTests: XCTestCase {
    private func bytes(_ text: String) -> Data { Data(text.utf8) }

    // MARK: Framing

    func testLinesSplitAcrossChunksAndSeveralInOneChunk() throws {
        var framer = JSONLFramer()
        XCTAssertEqual(try framer.push(bytes(#"{"type":"hel"#)), [])
        XCTAssertEqual(framer.pendingBytes, 12)
        let lines = try framer.push(bytes("lo_ok\"}\n{\"a\":1}\r\n\n{\"b\""))
        XCTAssertEqual(lines, [bytes(#"{"type":"hello_ok"}"#), bytes(#"{"a":1}"#)])
        XCTAssertEqual(try framer.push(bytes(":2}\n")), [bytes(#"{"b":2}"#)])
        XCTAssertEqual(framer.pendingBytes, 0)
    }

    func testALinePastTheCapFailsEvenBeforeItEnds() {
        var framer = JSONLFramer(maxLineBytes: 8)
        XCTAssertEqual(try framer.push(bytes("12345678\n")), [bytes("12345678")])
        XCTAssertThrowsError(try framer.push(bytes("123456789"))) { error in
            XCTAssertEqual(error as? JSONLFramer.Failure, .lineTooLong)
        }
        var complete = JSONLFramer(maxLineBytes: 8)
        XCTAssertThrowsError(try complete.push(bytes("123456789\n")))
        XCTAssertEqual(JSONLFramer.maxLineBytes, 4 * 1024 * 1024)
    }

    func testTheClientReadsHostLinesUpToSixtyFourMiBInManyChunks() throws {
        XCTAssertEqual(JSONLFramer.maxInboundLineBytes, 64 * 1024 * 1024)
        var framer = JSONLFramer(maxLineBytes: JSONLFramer.maxInboundLineBytes)
        let chunk = Data(repeating: UInt8(ascii: "a"), count: 64 * 1024)
        for _ in 0..<80 { XCTAssertEqual(try framer.push(chunk), []) }  // 5 MiB: past the outbound cap
        let lines = try framer.push(bytes("b\n{}"))
        XCTAssertEqual(lines.count, 1)
        XCTAssertEqual(lines.first?.count, 80 * 64 * 1024 + 1)
        XCTAssertEqual(lines.first?.last, UInt8(ascii: "b"))
        XCTAssertEqual(framer.pendingBytes, 2)
    }

    func testFramingAddsOneNewlineAndRefusesOversizeOrSplitMessages() throws {
        XCTAssertEqual(try JSONLFramer.frame(bytes(#"{"type":"cancel"}"#)), bytes("{\"type\":\"cancel\"}\n"))
        XCTAssertThrowsError(try JSONLFramer.frame(bytes("{\n}")))
        XCTAssertThrowsError(try JSONLFramer.frame(bytes("123456789"), maxLineBytes: 8))
    }

    // MARK: Raw spans

    func testMembersAndElementsKeepTheirExactBytes() throws {
        let line = bytes(#"{ "a" : {"x": "}\"]", "y":[1, 2]} , "b":[ {"k":"v"} ,"s\\n", 3.50, true, null ],"c":-1e3}"#)
        let members = try XCTUnwrap(RawJSON.members(of: line))
        XCTAssertEqual(members["a"], bytes(#"{"x": "}\"]", "y":[1, 2]}"#))
        XCTAssertEqual(members["c"], bytes("-1e3"))
        let elements = try XCTUnwrap(RawJSON.elements(of: try XCTUnwrap(members["b"])))
        XCTAssertEqual(
            elements, [bytes(#"{"k":"v"}"#), bytes(#""s\\n""#), bytes("3.50"), bytes("true"), bytes("null")])
        XCTAssertEqual(RawJSON.elements(of: bytes("[]")), [])
        XCTAssertNil(RawJSON.members(of: bytes("[1]")))
        XCTAssertNil(RawJSON.members(of: bytes(#"{"a":1"#)))
        XCTAssertNil(RawJSON.elements(of: bytes("[1,]")))
    }

    // MARK: Server messages

    func testRepliesDecodeAndAreMatchedByReplyTo() throws {
        let hello = try LuunaAgentInbound(
            line: bytes(
                #"{"type":"hello_ok","reply_to":"dw-1","profile":"daily-workspace","protocol":1,"#
                    + #""limits":{"max_tool_rounds":20,"max_output_tokens":64000},"models":["claude-opus-5-5"]}"#))
        XCTAssertEqual(
            hello,
            .reply(to: "dw-1", .helloOK(profile: "daily-workspace", protocolVersion: 1, models: ["claude-opus-5-5"])))
        let opened = try LuunaAgentInbound(
            line: bytes(
                #"{"type":"opened","reply_to":"dw-2","conversation_id":"c1","state":"parked","pending_tool_calls":"#
                    + #"[{"call_id":"toolu_1","name":"read_note","input":{"path":"a.md"},"park_token":"p1"}]}"#))
        let call = LuunaAgentToolCall(
            conversationID: "c1", turnID: nil, callID: "toolu_1", name: "read_note",
            input: bytes(#"{"path":"a.md"}"#), parkToken: "p1")
        XCTAssertEqual(
            opened, .reply(to: "dw-2", .opened(conversationID: "c1", state: "parked", pendingToolCalls: [call])))
        XCTAssertEqual(
            try LuunaAgentInbound(
                line: bytes(#"{"type":"accepted","reply_to":"dw-3","turn_id":"t1","duplicate":true}"#)),
            .reply(to: "dw-3", .accepted(turnID: "t1", duplicate: true)))
        XCTAssertEqual(
            try LuunaAgentInbound(
                line: bytes(#"{"type":"error","reply_to":"dw-4","code":"context_changed","message":"note text?"}"#)),
            .reply(to: "dw-4", .error(code: "context_changed")))
        XCTAssertEqual(
            try LuunaAgentInbound(line: bytes(#"{"type":"error","code":"unknown_type"}"#)),
            .unsolicitedError(code: "unknown_type"))
    }

    func testAssistantMessageKeepsTheProviderBytesAndEachBlock() throws {
        let thinking = #"{"type":"thinking","thinking":"Hmm","signature":"c2ln+/="}"#
        let tool = #"{"type":"tool_use","id":"toolu_1","name":"read_note","input":{"path":"a.md","max_bytes":10}}"#
        let message =
            #"{"id":"msg_1","type":"message","role":"assistant","model":"claude-opus-5-5","content":[ "#
            + thinking + " , " + tool + #" ],"stop_reason":"tool_use"}"#
        let line =
            #"{"type":"assistant_message","conversation_id":"c1","turn_id":"t1","round":1,"message":"# + message
            + #","usage":{"input_tokens":12,"output_tokens":3,"cache_read_input_tokens":100},"stop_reason":"tool_use"}"#
        guard case .event(.assistantMessage(let decoded)) = try LuunaAgentInbound(line: bytes(line)) else {
            return XCTFail("not an assistant message")
        }
        XCTAssertEqual(decoded.message, bytes(message))
        XCTAssertEqual(decoded.content, [bytes(thinking), bytes(tool)])
        XCTAssertEqual(decoded.model, "claude-opus-5-5")
        XCTAssertEqual(decoded.stopReason, "tool_use")
        XCTAssertEqual(decoded.round, 1)
        XCTAssertEqual(decoded.usage, ["input_tokens": 12, "output_tokens": 3, "cache_read_input_tokens": 100])
    }

    func testEventsDecodeAndUnknownTypesAreIgnored() throws {
        XCTAssertEqual(
            try LuunaAgentInbound(
                line: bytes(
                    #"{"type":"tool_call","conversation_id":"c1","turn_id":"t1","call_id":"toolu_2","#
                        + #""name":"get_agenda","input":{},"park_token":"p2"}"#)),
            .event(
                .toolCall(
                    LuunaAgentToolCall(
                        conversationID: "c1", turnID: "t1", callID: "toolu_2", name: "get_agenda", input: bytes("{}"),
                        parkToken: "p2"))))
        XCTAssertEqual(
            try LuunaAgentInbound(
                line: bytes(
                    #"{"type":"turn_finished","conversation_id":"c1","turn_id":"t1","stop_reason":"end_turn","#
                        + #""rounds":2,"usage":{"output_tokens":9}}"#)),
            .event(
                .turnFinished(
                    conversationID: "c1", turnID: "t1", stopReason: "end_turn", rounds: 2,
                    usage: ["output_tokens": 9])))
        XCTAssertEqual(
            try LuunaAgentInbound(
                line: bytes(
                    #"{"type":"turn_failed","conversation_id":"c1","turn_id":"t1","code":"provider_error","#
                        + #""message":"x"}"#)),
            .event(.turnFailed(conversationID: "c1", turnID: "t1", code: "provider_error")))
        XCTAssertEqual(
            try LuunaAgentInbound(line: bytes(#"{"type":"future_event","conversation_id":"c1","extra":[1]}"#)),
            .unknown(type: "future_event"))
        XCTAssertThrowsError(try LuunaAgentInbound(line: bytes(#"{"type":"tool_call","conversation_id":"c1"}"#)))
        XCTAssertThrowsError(try LuunaAgentInbound(line: bytes("[1]")))
    }

    func testHistoryKeepsRawAssistantMessages() throws {
        let assistant = #"{"role":"assistant","content":[{"type":"text","text":"Hi"}]}"#
        let line =
            #"{"type":"history","reply_to":"dw-9","turns":[{"turn_id":"t1","request_id":"r1","user":"Hi?","#
            + #""assistant":["# + assistant + #"],"state":"finished"}]}"#
        XCTAssertEqual(
            try LuunaAgentInbound(line: bytes(line)),
            .reply(
                to: "dw-9",
                .history(turns: [
                    LuunaAgentHistoryTurn(
                        turnID: "t1", requestID: "r1", state: "finished", assistant: [bytes(assistant)])
                ])))
    }

    func testSocketPathMustBeAnAbsoluteUnixSocketPath() throws {
        let socket = try JSONDecoder().decode(
            LuunaAgentSocket.self, from: bytes(#"{"socket":"/Users/b/.luuna-data/agent/agent.sock"}"#))
        XCTAssertTrue(socket.isUsable)
        XCTAssertFalse(LuunaAgentSocket(socket: "agent.sock").isUsable)
        XCTAssertFalse(LuunaAgentSocket(socket: "/" + String(repeating: "a", count: 120)).isUsable)
    }
}
