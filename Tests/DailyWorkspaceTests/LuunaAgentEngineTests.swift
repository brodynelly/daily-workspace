import DailyCore
import XCTest

@testable import DailyWorkspace

/// The opt-in Luuna engine against an in-memory agent host: the protocol exchange, tools run in the app, transcript
/// bytes, call deduplication, context forks and each way the host can be out of reach.
@MainActor
final class LuunaAgentEngineTests: XCTestCase {
    private var keys: FakeKeyStore!
    private var luunaKeys: FakeKeyStore!
    private var context: FakeAssistantContext!
    private var transport: FakeAgentTransport!
    private var host: FakeLuunaAgentHost!
    private var engine: LuunaAgentEngine!

    private let token = String(repeating: "ab", count: 32)
    private let thinking = #"{"type":"thinking","thinking":"Check the hub.","signature":"c2lnbmF0dXJl+/=="}"#
    private let readNote =
        #"{"type":"tool_use","id":"toolu_1","name":"read_note","#
        + #""input":{"path":"01-projects/alpha/hub.md","max_bytes":2000}}"#
    private let readInput = #"{"path":"01-projects/alpha/hub.md","max_bytes":2000}"#

    override func setUp() async throws {
        keys = FakeKeyStore()  // no Anthropic key: the Luuna engine never needs one
        luunaKeys = FakeKeyStore()
        luunaKeys.fake(LuunaAgentCredentials.tokenAccount).key = token
        context = FakeAssistantContext()
        transport = FakeAgentTransport()
        host = FakeLuunaAgentHost()
        var credentials = LuunaAgentCredentials(keys: luunaKeys)
        credentials.randomBytes = { Data(repeating: 7, count: $0) }
        engine = LuunaAgentEngine(credentials: credentials, locator: FakeAgentSocketLocator(), connector: host)
        engine.runtimeConnection = { LuunaConnection(origin: .standard, token: "runtime-token") }
        engine.makeRequestID = { "req-1" }
    }

    private func makeSession(engine selected: AssistantEngine = .luuna) -> AssistantSession {
        let session = AssistantSession(
            transport: transport, keyStore: keys, context: context, configuration: AssistantTestClock.configuration,
            luunaEngine: engine)
        var limits = AgentRuntimeLimits()
        limits.engine = selected
        session.applyRuntime(limits)
        return session
    }

    private func ask(_ session: AssistantSession, _ text: String) async {
        session.send(text)
        await session.waitForCompletion()
    }

    /// hello, open, submit; then one read_note round and a final answer.
    private func scriptToolRound(conversation: String = "c1", repeatCall: Bool = false) {
        host.respond = { [thinking, readNote, readInput] message in
            switch message.type {
            case "hello": return [HostLine.helloOK(message.id)]
            case "open": return [HostLine.opened(message.id, conversation)]
            case "submit":
                return [
                    HostLine.accepted(message.id, "t1"), HostLine.turnStarted(conversation, "t1"),
                    HostLine.assistant(conversation, "t1", [thinking, readNote], stop: "tool_use"),
                    HostLine.toolCall("toolu_1", "read_note", input: readInput, park: "p1", in: conversation),
                ]
            case "tool_result" where repeatCall && message.object["park_token"] as? String == "p1":
                // The host re-sends the same call (as after its own restart) with a new park token.
                return [
                    HostLine.toolResultOK(message.id),
                    HostLine.toolCall("toolu_1", "read_note", input: readInput, park: "p2", in: conversation),
                ]
            case "tool_result":
                return [
                    HostLine.toolResultOK(message.id, duplicate: repeatCall),
                    HostLine.assistant(conversation, "t1", [HostLine.text("Ship the beta.")], stop: "end_turn"),
                    HostLine.turnFinished(conversation, "t1"),
                ]
            default: return []
            }
        }
    }

    func testAToolRoundRunsInTheAppAndKeepsTheHostsBytes() async throws {
        scriptToolRound()
        let session = makeSession()
        var events: [AgentRunEvent] = []
        session.addRunObserver { events.append($0) }
        await ask(session, "What's next for alpha?")

        XCTAssertNil(session.error)
        XCTAssertEqual(session.turns.count, 1)
        XCTAssertEqual(session.turns.first?.finalAnswer, "Ship the beta.")
        XCTAssertEqual(context.calls, ["read_note(01-projects/alpha/hub.md, 2000)"])
        XCTAssertTrue(transport.requests.isEmpty, "no request goes to Anthropic from the app")
        XCTAssertEqual(host.messages.map(\.type), ["hello", "open", "submit", "tool_result"])

        // Assistant content enters the transcript as the exact bytes the host sent.
        XCTAssertEqual(session.transcript.count, 4)
        XCTAssertEqual(session.transcript[1].role, .assistant)
        XCTAssertEqual(session.transcript[1].content, [Data(thinking.utf8), Data(readNote.utf8)])
        XCTAssertEqual(session.transcript[2].role, .user)
        XCTAssertEqual(session.transcript[3].content, [Data(HostLine.text("Ship the beta.").utf8)])

        let hello = try XCTUnwrap(host.messages("hello").first?.object)
        XCTAssertEqual(hello["token"] as? String, token)
        XCTAssertEqual(hello["protocol"] as? Int, 1)
        XCTAssertEqual(hello["seal_key"] as? String, Data(repeating: 7, count: 32).base64EncodedString())
        XCTAssertEqual(luunaKeys.fake(LuunaAgentCredentials.sealKeyAccount).key, hello["seal_key"] as? String)

        let open = try XCTUnwrap(host.messages("open").first?.object)
        XCTAssertNil(open["conversation_id"])
        XCTAssertEqual(open["model"] as? String, "claude-opus-5-5")
        XCTAssertEqual(open["effort"] as? String, "low")
        XCTAssertEqual(open["max_output_tokens"] as? Int, AssistantRuntimeSettings.defaultMaxOutputTokens)
        XCTAssertTrue((open["system"] as? String ?? "").contains("read-only"))
        let tools = try XCTUnwrap(open["tools"] as? [[String: Any]])
        XCTAssertEqual(tools.compactMap { $0["name"] as? String }.count, AssistantTool.readOnly.count)
        XCTAssertEqual(Set(tools.flatMap(\.keys)), ["name", "description", "input_schema"])

        let submit = try XCTUnwrap(host.messages("submit").first?.object)
        XCTAssertEqual(submit["request_id"] as? String, "req-1")
        XCTAssertEqual(submit["conversation_id"] as? String, "c1")
        let content = try XCTUnwrap(submit["content"] as? [[String: Any]])
        XCTAssertEqual(content.last?["text"] as? String, "What's next for alpha?")

        let result = try XCTUnwrap(host.messages("tool_result").first?.object)
        XCTAssertEqual(result["call_id"] as? String, "toolu_1")
        XCTAssertEqual(result["park_token"] as? String, "p1")
        XCTAssertEqual(result["is_error"] as? Bool, false)
        XCTAssertTrue((result["content"] as? String ?? "").contains("Ship the beta."))

        XCTAssertTrue(events.contains(.requestStarted(request: 1)))
        XCTAssertTrue(events.contains(.toolStarted(name: "read_note")))
        XCTAssertEqual(session.lastRunSummary?.requests, 2)
        XCTAssertEqual(session.lastRunSummary?.toolCalls, 1)
        XCTAssertEqual(engine.luunaConversation(for: session.conversationID), "c1")
    }

    func testARepeatedCallIsAnsweredFromTheStoredResultNeverRunTwice() async throws {
        scriptToolRound(repeatCall: true)
        let session = makeSession()
        await ask(session, "What's next for alpha?")

        XCTAssertNil(session.error)
        XCTAssertEqual(context.calls, ["read_note(01-projects/alpha/hub.md, 2000)"], "ran once")
        let results = host.messages("tool_result").map(\.object)
        XCTAssertEqual(results.map { $0["park_token"] as? String }, ["p1", "p2"])
        XCTAssertEqual(results.map { $0["call_id"] as? String }, ["toolu_1", "toolu_1"])
        XCTAssertEqual(results[0]["content"] as? String, results[1]["content"] as? String)
        XCTAssertEqual(session.turns.first?.toolCalls.count, 1)
    }

    func testAChangedContextContinuesAsANewLuunaConversation() async throws {
        let opens = Counter()
        host.respond = { message in
            let known = message.object["conversation_id"] as? String
            switch message.type {
            case "hello": return [HostLine.helloOK(message.id)]
            case "open" where known == "c1": return [HostLine.error(message.id, "context_changed")]
            case "open":
                opens.value += 1
                return [HostLine.opened(message.id, "c\(opens.value)")]
            case "submit":
                let conversation = message.object["conversation_id"] as? String ?? ""
                return [
                    HostLine.accepted(message.id, "t1"),
                    HostLine.assistant(conversation, "t1", [HostLine.text("Done.")], stop: "end_turn"),
                    HostLine.turnFinished(conversation, "t1"),
                ]
            default: return []
            }
        }
        let session = makeSession()
        await ask(session, "First?")
        XCTAssertEqual(engine.luunaConversation(for: session.conversationID), "c1")
        await ask(session, "Second?")

        XCTAssertNil(session.error)
        XCTAssertEqual(session.turns.count, 2)
        XCTAssertEqual(host.messages("open").map { $0.object["conversation_id"] as? String }, [nil, "c1", nil])
        XCTAssertEqual(engine.luunaConversation(for: session.conversationID), "c2")
        XCTAssertEqual(host.messages("submit").last?.object["conversation_id"] as? String, "c2")
        XCTAssertEqual(host.connections, 2, "one connection per question")
    }

    func testEachWayTheHostIsOutOfReachIsItsOwnErrorNeverAnEmptyAnswer() async throws {
        let cases: [(String, () -> Void)] = [
            ("isn't running", { self.host.connectFailure = LuunaAgentLinkError.notListening }),
            ("rejected the agent token", { self.host.respond = { [HostLine.error($0.id, "unauthorized")] } }),
            ("Paste the Luuna agent token", { self.luunaKeys.fake(LuunaAgentCredentials.tokenAccount).key = nil }),
            ("still answering", {
                self.host.respond = { message in
                    switch message.type {
                    case "hello": return [HostLine.helloOK(message.id)]
                    case "open": return [HostLine.opened(message.id, "c1")]
                    default: return [HostLine.error(message.id, "busy")]
                    }
                }
            }),
            ("Connect Luuna in Settings", { self.engine.runtimeConnection = { nil } }),
        ]
        for (expected, setUpFailure) in cases {
            try await setUp()
            setUpFailure()
            let session = makeSession()
            await ask(session, "Hi")
            XCTAssertTrue(session.error?.contains(expected) == true, "\(expected): \(session.error ?? "no error")")
            XCTAssertTrue(session.turns.isEmpty, expected)
            XCTAssertTrue(session.transcript.isEmpty, expected)
        }
    }

    func testTheLocalEngineStaysTheDefaultAndNeverTouchesLuuna() async throws {
        keys.key = "sk-ant-test"
        transport = FakeAgentTransport([.success(agentResponse([.text("Local.")], stop: "end_turn"))])
        let session = makeSession(engine: .local)
        await ask(session, "Hi")

        XCTAssertEqual(session.turns.first?.answer, "Local.")
        XCTAssertEqual(transport.requests.count, 1)
        XCTAssertEqual(host.connections, 0)
        XCTAssertEqual(AgentRuntimeLimits().engine, .local)
        XCTAssertEqual(AgentRuntimeLimits(AssistantRuntimeSettings()).engine, .local)
    }

    func testRestartDraftsAlwaysRunLocally() {
        let session = makeSession()
        let draft = AssistantSession.LoopOptions(
            effort: .medium, schema: AssistantPrompt.restartSchema, generation: 0, showsProgress: false, trace: nil,
            readOnly: true)
        XCTAssertTrue(session.engine(for: draft) is LocalRunEngine)
        let chat = AssistantSession.LoopOptions(
            effort: .low, schema: nil, generation: 0, showsProgress: true, trace: nil)
        XCTAssertTrue(session.engine(for: chat) is LuunaAgentEngine)
    }

    func testSwitchingEnginesStartsANewConversation() async throws {
        keys.key = "sk-ant-test"
        transport = FakeAgentTransport([.success(agentResponse([.text("Local.")], stop: "end_turn"))])
        let session = makeSession(engine: .local)
        await ask(session, "Hi")
        let localFingerprint = session.contextFingerprint
        XCTAssertFalse(session.transcript.isEmpty)

        var limits = AgentRuntimeLimits()
        limits.engine = .luuna
        session.applyRuntime(limits)
        XCTAssertTrue(session.transcript.isEmpty)
        XCTAssertNotEqual(session.contextFingerprint, localFingerprint)
    }

    func testTheSealKeyIsMadeOnceAndAMalformedTokenIsRefused() throws {
        let keys = FakeKeyStore()
        var credentials = LuunaAgentCredentials(keys: keys)
        let draws = Counter()
        credentials.randomBytes = { count in
            draws.value += 1
            return Data(repeating: 9, count: count)
        }
        let first = try credentials.sealKey()
        XCTAssertEqual(first.count, 32)
        XCTAssertEqual(try credentials.sealKey(), first)
        XCTAssertEqual(draws.value, 1)

        XCTAssertThrowsError(try credentials.saveToken("not-a-token"))
        try credentials.saveToken("  \(String(repeating: "0f", count: 32))\n")
        XCTAssertEqual(try credentials.token(), String(repeating: "0f", count: 32))
        try credentials.saveToken("")
        XCTAssertNil(try credentials.token())

        keys.fake(LuunaAgentCredentials.sealKeyAccount).key = "c2hvcnQ="
        XCTAssertThrowsError(try credentials.sealKey(), "a damaged key is reported, never replaced")
        XCTAssertEqual(keys.fake(LuunaAgentCredentials.sealKeyAccount).key, "c2hvcnQ=")
    }
}

/// A count shared with a `@Sendable` closure in a test.
private final class Counter: @unchecked Sendable {
    var value = 0
}
