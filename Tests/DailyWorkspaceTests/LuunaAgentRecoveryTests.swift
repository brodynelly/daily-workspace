import DailyCore
import XCTest

@testable import DailyWorkspace

/// The Luuna engine when things go wrong mid-turn: reconnects and park tokens, the round limit, stopped and
/// duplicate turns, Stop after a write, deleting a cleared chat and an oversized message.
@MainActor
final class LuunaAgentRecoveryTests: XCTestCase {
    private var context: FakeAssistantContext!
    private var host: FakeLuunaAgentHost!
    private var engine: LuunaAgentEngine!

    private let readNote =
        #"{"type":"tool_use","id":"toolu_1","name":"read_note","#
        + #""input":{"path":"01-projects/alpha/hub.md","max_bytes":2000}}"#
    private let readInput = #"{"path":"01-projects/alpha/hub.md","max_bytes":2000}"#

    override func setUp() async throws {
        let luunaKeys = FakeKeyStore()
        luunaKeys.fake(LuunaAgentCredentials.tokenAccount).key = String(repeating: "ab", count: 32)
        context = FakeAssistantContext()
        host = FakeLuunaAgentHost()
        var credentials = LuunaAgentCredentials(keys: luunaKeys)
        credentials.randomBytes = { Data(repeating: 7, count: $0) }
        engine = LuunaAgentEngine(credentials: credentials, locator: FakeAgentSocketLocator(), connector: host)
        engine.runtimeConnection = { LuunaConnection(origin: .standard, token: "runtime-token") }
        engine.makeRequestID = { "req-1" }
    }

    private func makeSession(
        limits base: AgentRuntimeLimits = AgentRuntimeLimits(), workspace: AgentWorkspace? = nil
    ) -> AssistantSession {
        let session = AssistantSession(
            transport: FakeAgentTransport(), keyStore: FakeKeyStore(), context: context,
            configuration: AssistantTestClock.configuration, luunaEngine: engine)
        if let workspace { session.setWorkspace(workspace) }
        var limits = base
        limits.engine = .luuna
        session.applyRuntime(limits)
        return session
    }

    private func ask(_ session: AssistantSession, _ text: String) async {
        session.send(text)
        await session.waitForCompletion()
    }

    /// hello, open, submit; one answer with no tools.
    private func scriptAnswer() {
        host.respond = { message in
            switch message.type {
            case "hello": return [HostLine.helloOK(message.id)]
            case "open": return [HostLine.opened(message.id, "c1")]
            case "submit":
                return [
                    HostLine.accepted(message.id, "t1"),
                    HostLine.assistant("c1", "t1", [HostLine.text("Done.")], stop: "end_turn"),
                    HostLine.turnFinished("c1", "t1"),
                ]
            case "delete": return [HostLine.deleted(message.id)]
            default: return []
            }
        }
    }

    func testAfterAReconnectEachCallIsAnsweredOnceWithItsNewestParkToken() async throws {
        let second = #"{"type":"tool_use","id":"toolu_2","name":"read_note","input":{"path":"b.md","max_bytes":10}}"#
        let secondInput = #"{"path":"b.md","max_bytes":10}"#
        let final = HostLine.text("Ship the beta.")
        host.respond = { [readNote, readInput] message in
            let park = message.object["park_token"] as? String
            switch message.type {
            case "hello": return [HostLine.helloOK(message.id)]
            case "open" where message.connection == 1: return [HostLine.opened(message.id, "c1")]
            case "open":
                // Only `open` re-offers parked calls, each with a new token; neither result arrived.
                return [
                    HostLine.opened(
                        message.id, "c1", state: "parked",
                        pending: HostLine.pending("toolu_1", "read_note", input: readInput, park: "p2") + ","
                            + HostLine.pending("toolu_2", "read_note", input: secondInput, park: "q2"))
                ]
            case "submit":
                return [
                    HostLine.accepted(message.id, "t1"), HostLine.turnStarted("c1", "t1"),
                    HostLine.assistant("c1", "t1", [readNote, second], stop: "tool_use"),
                    HostLine.toolCall("toolu_1", "read_note", input: readInput, park: "p1"),
                    HostLine.toolCall("toolu_2", "read_note", input: secondInput, park: "q1"),
                ]
            case "tool_result" where park == "p1": return [HostLine.drop]
            case "tool_result" where park == "p2": return [HostLine.toolResultOK(message.id)]
            case "tool_result":
                return [
                    HostLine.toolResultOK(message.id), HostLine.turnStarted("c1", "t1"),
                    HostLine.assistant("c1", "t1", [final], stop: "end_turn"),
                    HostLine.textDelta("c1", "t1", "Ship the beta."), HostLine.turnFinished("c1", "t1"),
                ]
            case "history":
                return [
                    HostLine.history(
                        message.id, turn: "t1",
                        [
                            HostLine.message([readNote, second], stop: "tool_use"),
                            HostLine.message([final], stop: "end_turn"),
                        ])
                ]
            default: return []
            }
        }
        let session = makeSession()
        await ask(session, "What's next for alpha?")

        XCTAssertNil(session.error)
        XCTAssertEqual(context.calls.count, 2, "each call ran once")
        let results = host.messages("tool_result").map(\.object)
        XCTAssertEqual(results.map { $0["park_token"] as? String }, ["p1", "p2", "q2"], "never the stale q1")
        XCTAssertEqual(results[0]["content"] as? String, results[1]["content"] as? String)
        XCTAssertEqual(session.turns.first?.toolCalls.count, 2)
        XCTAssertEqual(session.turns.first?.finalAnswer, "Ship the beta.")
        XCTAssertEqual(session.transcript.count, 4, "rebuilt from history: question, round, results, answer")
        XCTAssertEqual(host.connections, 2)
    }

    func testTheRoundLimitIsSentAndItsFailureIsTheLocalLoopsError() async throws {
        host.respond = { [readNote] message in
            switch message.type {
            case "hello": return [HostLine.helloOK(message.id)]
            case "open": return [HostLine.opened(message.id, "c1")]
            case "submit":
                // The model still asked for tools on the last round: no call is parked, the turn fails.
                return [
                    HostLine.accepted(message.id, "t1"), HostLine.turnStarted("c1", "t1"),
                    HostLine.assistant("c1", "t1", [readNote], stop: "tool_use"),
                    HostLine.turnFailed("c1", "t1", "tool_limit"),
                ]
            default: return []
            }
        }
        let session = makeSession(limits: AgentRuntimeLimits(AssistantRuntimeSettings(maxToolRounds: 3)))
        await ask(session, "Dig deep")

        XCTAssertEqual(host.messages("open").first?.object["max_tool_rounds"] as? Int, 3)
        XCTAssertTrue(session.error?.contains("needed more than 3 rounds") == true, session.error ?? "no error")
        XCTAssertTrue(session.turns.isEmpty)
        XCTAssertTrue(context.calls.isEmpty)
        await engine.abandoning?.value
        XCTAssertTrue(host.messages("cancel").isEmpty, "Luuna already failed the turn")
    }

    func testAStoppedMessageEndsTheRunAndItsTurnFailedNeverReachesTheNextQuestion() async throws {
        let submits = Counter()
        host.respond = { message in
            switch message.type {
            case "hello": return [HostLine.helloOK(message.id)]
            case "open": return [HostLine.opened(message.id, "c1")]
            case "submit" where submits.value == 0:
                submits.value += 1
                return [
                    HostLine.accepted(message.id, "t1"),
                    HostLine.assistant("c1", "t1", [HostLine.text("No.")], stop: "refusal"),
                    HostLine.textDelta("c1", "t1", "No."), HostLine.turnFailed("c1", "t1", "stopped"),
                ]
            case "submit":
                return [
                    HostLine.accepted(message.id, "t2"),
                    HostLine.assistant("c1", "t2", [HostLine.text("Sure.")], stop: "end_turn"),
                    HostLine.textDelta("c1", "t2", "Sure."), HostLine.turnFinished("c1", "t2"),
                ]
            default: return []
            }
        }
        let session = makeSession()
        await ask(session, "Something odd")
        XCTAssertTrue(session.error?.contains("declined this request") == true, session.error ?? "no error")
        XCTAssertTrue(session.turns.isEmpty)
        await engine.abandoning?.value
        XCTAssertTrue(host.messages("cancel").isEmpty, "Luuna fails a stopped turn itself")

        await ask(session, "Something else")
        XCTAssertNil(session.error)
        XCTAssertEqual(session.turns.map(\.finalAnswer), ["Sure."])
    }

    func testADuplicateAcceptAfterTheTurnEndedReadsItFromHistory() async throws {
        host.respond = { message in
            switch message.type {
            case "hello": return [HostLine.helloOK(message.id)]
            case "open": return [HostLine.opened(message.id, "c1")]
            case "submit" where message.connection == 1: return [HostLine.drop]
            case "submit": return [HostLine.accepted(message.id, "t1", duplicate: true)]
            case "history":
                let usage = #"{"input_tokens":30,"output_tokens":7}"#
                let done = HostLine.message([HostLine.text("Done.")], stop: "end_turn", usage: usage)
                return [HostLine.history(message.id, turn: "t1", [done])]
            default: return []
            }
        }
        let session = makeSession()
        await ask(session, "Hi")

        XCTAssertNil(session.error)
        XCTAssertEqual(session.turns.first?.finalAnswer, "Done.")
        XCTAssertEqual(host.messages.map(\.type), ["hello", "open", "submit", "hello", "open", "submit", "history"])
        XCTAssertEqual(host.messages("history").first?.object["turn_id"] as? String, "t1", "one turn only (A12)")
        // The answer read from history keeps its usage and counts as the run's one request.
        XCTAssertEqual(session.lastRunSummary?.requests, 1)
        XCTAssertEqual(session.lastRunSummary?.usage.outputTokens, 7)
        XCTAssertEqual(session.lastRunSummary?.usage.inputTokens, 30)
        XCTAssertEqual(session.turns.first?.contextTokens, 30, "the last message sets the context size")
    }

    func testStopAfterAWriteKeepsItAndCancelsKeepingTheCompletedPart() async throws {
        let createNote =
            #"{"type":"tool_use","id":"toolu_w","name":"create_note","#
            + #""input":{"path":"00-inbox/idea.md","text":"An idea","summary":"why"}}"#
        let createInput = #"{"path":"00-inbox/idea.md","text":"An idea","summary":"why"}"#
        host.respond = { message in
            switch message.type {
            case "hello": return [HostLine.helloOK(message.id)]
            case "open": return [HostLine.opened(message.id, "c1")]
            case "submit":
                return [
                    HostLine.accepted(message.id, "t1"), HostLine.turnStarted("c1", "t1"),
                    HostLine.assistant("c1", "t1", [createNote], stop: "tool_use"),
                    HostLine.toolCall("toolu_w", "create_note", input: createInput, park: "w1"),
                ]
            case "tool_result": return [HostLine.toolResultOK(message.id)]
            case "cancel": return [Self.cancelledTurn(message.id, turn: "t1", state: "cancelled_partial")]
            default: return []
            }
        }
        let workspace = HookedAgentWorkspace()
        let session = makeSession(
            limits: AgentRuntimeLimits(AssistantRuntimeSettings(), agent: AgentSettings()), workspace: workspace)
        workspace.onPropose = { session.stop() }  // Stop while the write is landing
        await ask(session, "Save this idea")
        await engine.abandoning?.value

        XCTAssertEqual(workspace.base.requests, [.create(path: "00-inbox/idea.md", text: "An idea")])
        XCTAssertEqual(session.turns.count, 1, "the write is kept")
        XCTAssertEqual(session.turns.first?.toolCalls.map(\.name), ["create_note"])
        XCTAssertEqual(session.transcript.count, 4, "question, the write round, its result, the stop note")
        let tail = host.messages.suffix(2)
        XCTAssertEqual(tail.map(\.type), ["tool_result", "cancel"])
        XCTAssertEqual(tail.first?.object["park_token"] as? String, "w1")
        XCTAssertEqual(tail.last?.object["keep_partial"] as? Bool, true)
    }
}

extension LuunaAgentRecoveryTests {
    private nonisolated static func cancelledTurn(_ id: String, turn: String, state: String) -> String {
        #"{"type":"cancelled","reply_to":"\#(id)","state":"idle","turn_id":"\#(turn)","turn_state":"\#(state)"}"#
    }

    private func stopBeforeSubmitReply(turnAlreadyFinished: Bool) async -> AssistantSession {
        let stop = StopAfterSubmit()
        let connector = StopAfterSubmitConnector(host: host, stop: stop)
        let newEngine = LuunaAgentEngine(
            credentials: engine.credentials, locator: FakeAgentSocketLocator(), connector: connector)
        newEngine.runtimeConnection = engine.runtimeConnection
        engine = newEngine
        host.respond = { message in
            let known = message.object["conversation_id"] as? String
            switch message.type {
            case "hello": return [HostLine.helloOK(message.id)]
            case "open": return [HostLine.opened(message.id, known ?? (message.connection == 1 ? "c1" : "c2"))]
            case "submit" where message.connection == 1 && !turnAlreadyFinished:
                return [HostLine.accepted(message.id, "t1")]
            case "submit":
                let conversation = known ?? ""
                let turn = message.connection == 1 ? "t1" : "t2"
                return [
                    HostLine.accepted(message.id, turn),
                    HostLine.assistant(conversation, turn, [HostLine.text("Done.")], stop: "end_turn"),
                    HostLine.turnFinished(conversation, turn),
                ]
            case "cancel":
                return [
                    turnAlreadyFinished
                        ? HostLine.cancelled(message.id)
                        : Self.cancelledTurn(message.id, turn: "t1", state: "cancelled")
                ]
            case "delete": return [HostLine.deleted(message.id)]
            default: return []
            }
        }
        let session = makeSession()
        stop.session = session
        await ask(session, "Stop before acceptance")
        XCTAssertTrue(session.turns.isEmpty)
        return session
    }

    func testStopBeforeTheSubmitReplyCancelsThatConversationBeforeItsNextTurn() async {
        let session = await stopBeforeSubmitReply(turnAlreadyFinished: false)
        await ask(session, "Follow up now")
        let requests = host.messages.filter { ["open", "submit", "cancel"].contains($0.type) }
        XCTAssertEqual(requests.map(\.type), ["open", "submit", "cancel", "open", "submit"])
        XCTAssertEqual(host.messages("cancel").first?.object["conversation_id"] as? String, "c1")
        XCTAssertEqual(host.messages("cancel").first?.connection, 1)
        XCTAssertEqual(host.messages("open").last?.object["conversation_id"] as? String, "c1")
        XCTAssertTrue(host.messages("delete").isEmpty)
        XCTAssertEqual(session.turns.map(\.question), ["Follow up now"])
    }

    func testStopBeforeTheSubmitReplyDiscardsTheHostConversationIfTheTurnAlreadyFinished() async {
        let session = await stopBeforeSubmitReply(turnAlreadyFinished: true)
        await ask(session, "Follow up now")
        await engine.deletion?.value

        XCTAssertNil(host.messages("open").last?.object["conversation_id"])
        XCTAssertEqual(host.messages("submit").last?.object["conversation_id"] as? String, "c2")
        XCTAssertEqual(host.messages("delete").map { $0.object["conversation_id"] as? String }, ["c1"])
        XCTAssertEqual(session.turns.map(\.question), ["Follow up now"])
    }

    func testLeavingAFiledChatKeepsTheSameLuunaConversationForReopening() async throws {
        scriptAnswer()
        let session = makeSession()
        await ask(session, "First question")
        let filed = try XCTUnwrap(session.archivedConversation())

        session.leaveConversation()
        XCTAssertTrue(session.turns.isEmpty)
        XCTAssertNotEqual(session.conversationID, filed.id)
        XCTAssertTrue(session.restore(filed), "same-context chat can resume against the original Luuna conversation")
        await ask(session, "Follow up")

        XCTAssertEqual(host.messages("open").last?.object["conversation_id"] as? String, "c1")
        XCTAssertTrue(host.messages("delete").isEmpty)
    }

    func testClearingAChatDeletesLuunasCopy() async throws {
        scriptAnswer()
        let session = makeSession()
        await ask(session, "Hi")
        let chat = session.conversationID
        XCTAssertTrue(engine.knows(chat))

        session.clear()
        await engine.deletion?.value
        XCTAssertFalse(engine.knows(chat))
        XCTAssertEqual(host.messages("delete").map { $0.object["conversation_id"] as? String }, ["c1"])
        XCTAssertEqual(host.messages("delete").first?.connection, 2, "on its own connection")
    }

    func testAnOversizedQuestionHasItsOwnError() async throws {
        scriptAnswer()
        let session = makeSession()
        await ask(session, String(repeating: "a", count: JSONLFramer.maxLineBytes))
        XCTAssertTrue(session.error?.contains("4 MiB message limit") == true, session.error ?? "no error")
        XCTAssertTrue(host.messages("submit").isEmpty)
    }
}

/// A count shared with a `@Sendable` closure in a test.
private final class Counter: @unchecked Sendable {
    var value = 0
}

@MainActor
private final class StopAfterSubmit {
    weak var session: AssistantSession?

    func stop() {
        session?.stop()
        session = nil
    }
}

private struct StopAfterSubmitConnector: LuunaAgentConnecting {
    let host: FakeLuunaAgentHost
    let stop: StopAfterSubmit

    func connect(to socketPath: String) async throws -> any LuunaAgentConnection {
        StopAfterSubmitConnection(base: try await host.connect(to: socketPath), stop: stop)
    }
}

private final class StopAfterSubmitConnection: LuunaAgentConnection {
    let base: any LuunaAgentConnection
    let stop: StopAfterSubmit

    init(base: any LuunaAgentConnection, stop: StopAfterSubmit) {
        self.base = base
        self.stop = stop
    }

    func send(_ message: Data) async throws {
        try await base.send(message)
        if parseJSONObject(message)?["type"] as? String == "submit" { await stop.stop() }
    }

    func receive() async throws -> Data? { try await base.receive() }
    func close() { base.close() }
}
