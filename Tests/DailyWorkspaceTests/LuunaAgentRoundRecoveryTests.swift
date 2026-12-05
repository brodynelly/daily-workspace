import DailyCore
import XCTest

@testable import DailyWorkspace

/// The Luuna engine after the stream drops mid-round, a notice that outlives a failed follow-up, and the socket
/// cache following the runtime connection.
@MainActor
final class LuunaAgentRoundRecoveryTests: XCTestCase {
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
        var requests = 0
        engine.makeRequestID = {
            requests += 1
            return "req-\(requests)"
        }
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

    func testAWriteReofferedFromAMissedMessageKeepsItsRoundWhenTheTurnThenFails() async throws {
        host.respond = { [createNote, createInput] message in
            switch message.type {
            case "hello": return [HostLine.helloOK(message.id)]
            case "open" where message.connection == 1: return [HostLine.opened(message.id, "c1")]
            case "open":
                return [
                    HostLine.opened(
                        message.id, "c1", state: "parked",
                        pending: HostLine.pending("toolu_w", "create_note", input: createInput, park: "w2"))
                ]
            // The stream drops before the message with the write arrives.
            case "submit":
                return [HostLine.accepted(message.id, "t1"), HostLine.turnStarted("c1", "t1"), HostLine.drop]
            case "history":
                return [HostLine.history(message.id, turn: "t1", [HostLine.message([createNote], stop: "tool_use")])]
            case "tool_result":
                return [HostLine.toolResultOK(message.id), HostLine.turnFailed("c1", "t1", "provider_error")]
            case "delete": return [HostLine.deleted(message.id)]
            default: return []
            }
        }
        let workspace = HookedAgentWorkspace()
        let session = makeSession(workspace: workspace)
        await ask(session, "Save this idea")

        XCTAssertNotNil(session.error)
        XCTAssertEqual(workspace.base.requests, [.create(path: "00-inbox/idea.md", text: "An idea")])
        XCTAssertEqual(host.messages("history").first?.object["turn_id"] as? String, "t1")
        let kept = session.transcript.map { message in
            (message.role, message.content.compactMap { String(bytes: $0, encoding: .utf8) }.joined())
        }
        XCTAssertTrue(kept.contains { $0.0 == .assistant && $0.1.contains("toolu_w") }, "the round with the write")
        XCTAssertTrue(kept.contains { $0.0 == .user && $0.1.contains("tool_result") }, "and its result")
    }

    func testANoticeOutlivesAFollowUpThatFailsBeforeChangingAnything() async throws {
        host.respond = { [createNote, createInput] message in
            let known = message.object["conversation_id"] as? String
            let request = message.object["request_id"] as? String
            switch message.type {
            case "hello": return [HostLine.helloOK(message.id)]
            case "open" where known == nil && message.connection == 1: return [HostLine.opened(message.id, "c1")]
            case "open" where known == nil: return [HostLine.opened(message.id, "c2")]
            case "open": return [HostLine.opened(message.id, known ?? "")]
            case "submit" where request == "req-1":
                return [
                    HostLine.accepted(message.id, "t1"), HostLine.turnStarted("c1", "t1"),
                    HostLine.assistant("c1", "t1", [createNote], stop: "tool_use"),
                    HostLine.toolCall("toolu_w", "create_note", input: createInput, park: "w1"),
                ]
            case "tool_result":
                return [HostLine.toolResultOK(message.id), HostLine.turnFailed("c1", "t1", "provider_error")]
            // The follow-up carrying the notice fails too, before changing anything; Luuna drops it from replay.
            case "submit" where request == "req-2":
                return [HostLine.accepted(message.id, "t2"), HostLine.turnFailed("c2", "t2", "provider_error")]
            case "submit":
                return [
                    HostLine.accepted(message.id, "t3"),
                    HostLine.assistant("c2", "t3", [HostLine.text("It's saved.")], stop: "end_turn"),
                    HostLine.turnFinished("c2", "t3"),
                ]
            case "delete": return [HostLine.deleted(message.id)]
            default: return []
            }
        }
        let session = makeSession(workspace: HookedAgentWorkspace())
        await ask(session, "Save this idea")
        await engine.abandoning?.value
        await ask(session, "Did it save?")
        await engine.abandoning?.value
        XCTAssertNotNil(session.error)
        await ask(session, "Did it save?")
        XCTAssertNil(session.error)

        let submits = host.messages("submit")
        XCTAssertEqual(submits.count, 3)
        XCTAssertTrue(texts(of: submits[1]).contains { $0.contains("earlier_answer_failed") })
        XCTAssertTrue(texts(of: submits[2]).contains { $0.contains("earlier_answer_failed") }, "sent again")
        XCTAssertNil(engine.carriedNotice(for: session.conversationID), "dropped once a turn carrying it finished")
    }

    func testALateKeepPartialConfirmationForALetGoConversationKeepsTheNotice() async throws {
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
            // The write landed, then the connection died: Luuna never confirmed keeping it.
            case "tool_result": return [HostLine.drop]
            // The next question, carrying the notice in a new conversation, fails before changing anything.
            case "submit":
                return [HostLine.accepted(message.id, "t2"), HostLine.turnFailed("c2", "t2", "provider_error")]
            case "delete": return [HostLine.deleted(message.id)]
            default: return []
            }
        }
        engine.maxReconnects = 0
        let session = makeSession(workspace: HookedAgentWorkspace())
        await ask(session, "Save this idea")
        await engine.abandoning?.value
        await ask(session, "Did it save?")
        await engine.abandoning?.value
        XCTAssertNotNil(engine.carriedNotice(for: session.conversationID))

        // A confirmation for the conversation the chat already let go arrives late.
        engine.confirmPartialCancel(session.conversationID, in: "c1")
        XCTAssertNotNil(engine.carriedNotice(for: session.conversationID), "the notice for c2 stays")
    }

    func testTheSocketIsReadAgainWhenTheRuntimeConnectionChanges() async throws {
        let locator = CountingSocketLocator()
        engine = LuunaAgentEngine(credentials: engine.credentials, locator: locator, connector: host)
        var token = "first"
        engine.runtimeConnection = { LuunaConnection(origin: .standard, token: token) }

        let first = try await engine.socket()
        let again = try await engine.socket()
        token = "second"
        let changed = try await engine.socket()

        XCTAssertEqual(first, "/tmp/luuna-test/first.sock")
        XCTAssertEqual(again, first)
        XCTAssertEqual(changed, "/tmp/luuna-test/second.sock")
        XCTAssertEqual(locator.tokens, ["first", "second"])
    }
}

/// Answers `lu agent socket` with a path named after the connection's token, and records each read.
final class CountingSocketLocator: LuunaAgentSocketLocating, @unchecked Sendable {
    private let lock = NSLock()
    private var read: [String] = []
    var tokens: [String] { lock.withLock { read } }

    func agentSocket(_ connection: LuunaConnection) async throws -> LuunaAgentSocket {
        lock.withLock { read.append(connection.token) }
        return LuunaAgentSocket(socket: "/tmp/luuna-test/\(connection.token).sock")
    }
}
