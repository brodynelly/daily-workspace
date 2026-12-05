import DailyCore
import XCTest

@testable import DailyWorkspace

/// The Luuna engine when Luuna ends a turn on its own: a failure after a write, and a turn that ended while the
/// stream was down. Also which credential lets the chat ask on each engine.
@MainActor
final class LuunaAgentFailedTurnTests: XCTestCase {
    private var host: FakeLuunaAgentHost!
    private var engine: LuunaAgentEngine!

    private let createNote =
        #"{"type":"tool_use","id":"toolu_w","name":"create_note","#
        + #""input":{"path":"00-inbox/idea.md","text":"An idea","summary":"why"}}"#
    private let createInput = #"{"path":"00-inbox/idea.md","text":"An idea","summary":"why"}"#

    override func setUp() async throws {
        let luunaKeys = FakeKeyStore()
        luunaKeys.fake(LuunaAgentCredentials.tokenAccount).key = String(repeating: "ab", count: 32)
        host = FakeLuunaAgentHost()
        var credentials = LuunaAgentCredentials(keys: luunaKeys)
        credentials.randomBytes = { Data(repeating: 7, count: $0) }
        engine = LuunaAgentEngine(credentials: credentials, locator: FakeAgentSocketLocator(), connector: host)
        engine.runtimeConnection = { LuunaConnection(origin: .standard, token: "runtime-token") }
        engine.makeRequestID = { "req-1" }
    }

    private func makeSession(workspace: AgentWorkspace? = nil) -> AssistantSession {
        let session = AssistantSession(
            transport: FakeAgentTransport(), keyStore: FakeKeyStore(), context: FakeAssistantContext(),
            configuration: AssistantTestClock.configuration, luunaEngine: engine)
        if let workspace { session.setWorkspace(workspace) }
        var limits = AgentRuntimeLimits(AssistantRuntimeSettings(), agent: AgentSettings())
        limits.engine = .luuna
        session.applyRuntime(limits)
        return session
    }

    private func ask(_ session: AssistantSession, _ text: String) async {
        session.send(text)
        await session.waitForCompletion()
    }

    private func texts(of submit: FakeLuunaAgentHost.Message) -> [String] {
        (submit.object["content"] as? [[String: Any]] ?? []).compactMap { $0["text"] as? String }
    }

    func testALostConnectionAfterAWriteStartsANewLuunaConversationThatNamesTheChange() async throws {
        host.respond = { [createNote, createInput] message in
            let known = message.object["conversation_id"] as? String
            switch message.type {
            case "hello": return [HostLine.helloOK(message.id)]
            case "open" where known == nil && message.connection == 1: return [HostLine.opened(message.id, "c1")]
            case "open" where known == nil: return [HostLine.opened(message.id, "c2")]
            case "open": return [HostLine.opened(message.id, known ?? "")]
            case "submit" where known == "c1":
                return [
                    HostLine.accepted(message.id, "t1"), HostLine.turnStarted("c1", "t1"),
                    HostLine.assistant("c1", "t1", [createNote], stop: "tool_use"),
                    HostLine.toolCall("toolu_w", "create_note", input: createInput, park: "w1"),
                ]
            // The write landed, then the connection died before Luuna could confirm anything.
            case "tool_result": return [HostLine.drop]
            case "submit":
                return [
                    HostLine.accepted(message.id, "t2"),
                    HostLine.assistant("c2", "t2", [HostLine.text("It's saved.")], stop: "end_turn"),
                    HostLine.turnFinished("c2", "t2"),
                ]
            case "delete": return [HostLine.deleted(message.id)]
            default: return []
            }
        }
        engine.maxReconnects = 0
        let workspace = HookedAgentWorkspace()
        let session = makeSession(workspace: workspace)
        await ask(session, "Save this idea")
        await engine.abandoning?.value

        XCTAssertNotNil(session.error)
        XCTAssertEqual(workspace.base.requests, [.create(path: "00-inbox/idea.md", text: "An idea")])

        await ask(session, "Did it save?")
        await engine.deletion?.value
        XCTAssertNil(session.error)
        XCTAssertNil(host.messages("open").last?.object["conversation_id"] as? String, "a new Luuna conversation")
        XCTAssertEqual(host.messages("delete").map { $0.object["conversation_id"] as? String }, ["c1"])
        let note = try XCTUnwrap(host.messages("submit").last.flatMap { texts(of: $0).first })
        XCTAssertTrue(note.contains("earlier_answer_failed") && note.contains("create_note"), note)
    }

    func testAFailedTurnAfterAWriteStartsANewLuunaConversationThatNamesTheChange() async throws {
        host.respond = { [createNote, createInput] message in
            let known = message.object["conversation_id"] as? String
            switch message.type {
            case "hello": return [HostLine.helloOK(message.id)]
            case "open" where known == nil && message.connection == 1: return [HostLine.opened(message.id, "c1")]
            case "open" where known == nil: return [HostLine.opened(message.id, "c2")]
            case "open": return [HostLine.opened(message.id, known ?? "")]
            case "submit" where known == "c1":
                return [
                    HostLine.accepted(message.id, "t1"), HostLine.turnStarted("c1", "t1"),
                    HostLine.assistant("c1", "t1", [createNote], stop: "tool_use"),
                    HostLine.toolCall("toolu_w", "create_note", input: createInput, park: "w1"),
                ]
            case "tool_result":
                // The write landed; then the provider failed the turn, which Luuna leaves out of its replay.
                return [HostLine.toolResultOK(message.id), HostLine.turnFailed("c1", "t1", "provider_error")]
            case "submit":
                return [
                    HostLine.accepted(message.id, "t2"),
                    HostLine.assistant("c2", "t2", [HostLine.text("It's saved.")], stop: "end_turn"),
                    HostLine.turnFinished("c2", "t2"),
                ]
            case "delete": return [HostLine.deleted(message.id)]
            default: return []
            }
        }
        let workspace = HookedAgentWorkspace()
        let session = makeSession(workspace: workspace)
        await ask(session, "Save this idea")
        await engine.abandoning?.value
        await engine.deletion?.value

        XCTAssertNotNil(session.error)
        XCTAssertEqual(workspace.base.requests, [.create(path: "00-inbox/idea.md", text: "An idea")])
        XCTAssertEqual(session.turns.count, 1, "the app keeps the write")
        XCTAssertFalse(engine.knows(session.conversationID), "Luuna's copy, which dropped the write, is let go")
        XCTAssertEqual(host.messages("delete").map { $0.object["conversation_id"] as? String }, ["c1"])
        XCTAssertTrue(host.messages("cancel").isEmpty, "Luuna already failed the turn")

        await ask(session, "Did it save?")
        XCTAssertNil(session.error)
        XCTAssertEqual(session.turns.last?.finalAnswer, "It's saved.")
        let opens = host.messages("open")
        XCTAssertNil(opens.last?.object["conversation_id"] as? String, "a new Luuna conversation")
        let submits = host.messages("submit")
        XCTAssertEqual(submits.count, 2)
        XCTAssertFalse(texts(of: submits[0]).contains { $0.contains("earlier_answer_failed") })
        let note = try XCTUnwrap(texts(of: submits[1]).first)
        XCTAssertTrue(note.contains("earlier_answer_failed") && note.contains("create_note"), note)
        XCTAssertTrue(texts(of: submits[1]).last?.contains("Did it save?") == true)
        XCTAssertNil(engine.carriedNotice(for: session.conversationID), "named once")
    }

    func testAFailedTurnWithoutAWriteKeepsTheLuunaConversation() async throws {
        host.respond = { message in
            switch message.type {
            case "hello": return [HostLine.helloOK(message.id)]
            case "open": return [HostLine.opened(message.id, "c1")]
            case "submit":
                return [HostLine.accepted(message.id, "t1"), HostLine.turnFailed("c1", "t1", "provider_error")]
            default: return []
            }
        }
        let session = makeSession()
        await ask(session, "Hi")
        await engine.deletion?.value

        XCTAssertNotNil(session.error)
        XCTAssertTrue(engine.knows(session.conversationID))
        XCTAssertTrue(host.messages("delete").isEmpty)
        XCTAssertNil(engine.carriedNotice(for: session.conversationID))
    }

    func testATurnThatEndedWhileTheStreamWasDownIsReadFromHistoryAtOnce() async throws {
        host.respond = { message in
            switch message.type {
            case "hello": return [HostLine.helloOK(message.id)]
            case "open": return [HostLine.opened(message.id, "c1")]
            // Accepted, then the stream drops; by the reconnect's `open` the turn is over (idle, nothing parked).
            case "submit": return [HostLine.accepted(message.id, "t1"), HostLine.drop]
            case "history":
                let done = HostLine.message([HostLine.text("Done.")], stop: "end_turn")
                return [HostLine.history(message.id, turn: "t1", [done])]
            default: return []
            }
        }
        let session = makeSession()
        await ask(session, "Hi")

        XCTAssertNil(session.error)
        XCTAssertEqual(session.turns.first?.finalAnswer, "Done.")
        XCTAssertEqual(host.messages.map(\.type), ["hello", "open", "submit", "hello", "open", "history"])
        XCTAssertEqual(host.connections, 2, "no further reconnect waiting for an event that never comes")
    }

    func testTheLuunaEngineAsksWithTheAgentTokenNotTheAppKey() throws {
        let appKey = FakeKeyStore()
        let agentToken = FakeKeyStore()
        let key = AssistantKey(store: appKey, openRouterStore: FakeKeyStore(), agentTokenStore: agentToken)
        XCTAssertFalse(key.canAsk)

        key.setEngine(.luuna)
        XCTAssertFalse(key.canAsk)
        agentToken.key = String(repeating: "ab", count: 32)
        key.refreshAgentToken()
        XCTAssertTrue(key.canAsk, "no app key needed")
        XCTAssertFalse(key.isSaved)

        key.setEngine(.local)
        XCTAssertFalse(key.canAsk, "the local engine still needs the app's key")
        try key.save("sk-test")
        XCTAssertTrue(key.canAsk)
        XCTAssertEqual(agentToken.key, String(repeating: "ab", count: 32), "the app key never lands in Luuna's slot")
    }
}
