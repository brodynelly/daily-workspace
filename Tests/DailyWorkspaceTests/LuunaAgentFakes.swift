import DailyCore
import Foundation

@testable import DailyWorkspace

/// An in-memory Luuna agent host. Every client message is recorded and answered with the lines `respond` returns
/// for it; a connection whose queue runs dry reads as closed, like a dropped socket, and so does the line
/// `HostLine.drop`. Like the real host, a script re-offers a parked call only in `opened`, and sends
/// `assistant_message`, then `text_delta`, then the round's `tool_call`s.
final class FakeLuunaAgentHost: LuunaAgentConnecting, @unchecked Sendable {
    struct Message {
        let type: String
        let id: String
        let object: [String: Any]
        let raw: Data
        /// Which connection carried it, from 1.
        let connection: Int
    }

    private let lock = NSLock()
    private var recorded: [Message] = []
    private var opened = 0
    /// Thrown by `connect` instead of connecting (no socket, refused).
    var connectFailure: Error?
    /// The lines that answer one message.
    var respond: (Message) -> [String] = { _ in [] }

    var messages: [Message] { lock.withLock { recorded } }
    var connections: Int { lock.withLock { opened } }
    func messages(_ type: String) -> [Message] { messages.filter { $0.type == type } }

    func connect(to socketPath: String) async throws -> any LuunaAgentConnection {
        if let connectFailure { throw connectFailure }
        let number = lock.withLock {
            opened += 1
            return opened
        }
        return FakeLuunaAgentConnection(host: self, number: number)
    }

    fileprivate func receive(_ data: Data, on connection: Int) -> [Data] {
        let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        let message = Message(
            type: object["type"] as? String ?? "", id: object["id"] as? String ?? "", object: object, raw: data,
            connection: connection)
        lock.withLock { recorded.append(message) }
        return respond(message).map { Data($0.utf8) }
    }
}

final class FakeLuunaAgentConnection: LuunaAgentConnection, @unchecked Sendable {
    private let host: FakeLuunaAgentHost
    private let number: Int
    private let lock = NSLock()
    private var lines: [Data] = []
    private var dropped = false
    private(set) var isClosed = false

    init(host: FakeLuunaAgentHost, number: Int) {
        self.host = host
        self.number = number
    }

    func send(_ message: Data) async throws {
        _ = try UnixSocketAgentConnection.frame(message)
        guard !lock.withLock({ dropped }) else { throw LuunaAgentLinkError.dropped }
        let replies = host.receive(message, on: number)
        lock.withLock { lines += replies }
    }

    func receive() async throws -> Data? {
        try Task.checkCancellation()
        return lock.withLock {
            guard !dropped, !lines.isEmpty else { return nil }
            let line = lines.removeFirst()
            if line == Data(HostLine.drop.utf8) {
                dropped = true
                return nil
            }
            return line
        }
    }

    func close() {
        lock.withLock { isClosed = true }
    }
}

struct FakeAgentSocketLocator: LuunaAgentSocketLocating {
    var result: Result<LuunaAgentSocket, LuunaReadFailure> = .success(
        LuunaAgentSocket(socket: "/tmp/luuna-test/agent/agent.sock"))

    func agentSocket(_ connection: LuunaConnection) async throws -> LuunaAgentSocket {
        try result.get()
    }
}

/// A workspace whose every write runs `onPropose` first (to press Stop while a write is landing).
final class HookedAgentWorkspace: AgentWorkspace, @unchecked Sendable {
    let base = FakeAgentWorkspace()
    var onPropose: (@MainActor @Sendable () -> Void)?

    func propose(_ request: VaultChangeRequest, summary: String, run: AgentRunContext) async throws
        -> VaultChangeOutcome
    {
        if let onPropose { await MainActor.run { onPropose() } }
        return try await base.propose(request, summary: summary, run: run)
    }

    func memory(_ command: AgentMemoryCommand) async throws -> String {
        try await base.memory(command)
    }
}

/// Server lines of protocol v1, as the host would send them.
enum HostLine {
    /// Not a protocol line: the fake connection drops when it reaches it.
    static let drop = "<drop>"

    static func helloOK(_ id: String, models: String = #"["claude-opus-5-5"]"#) -> String {
        #"{"type":"hello_ok","reply_to":"\#(id)","profile":"daily-workspace","protocol":1,"#
            + #""models":\#(models)}"#
    }

    /// An `error` that answers no request, as the host's peer check sends before `hello`.
    static func unsolicited(_ code: String) -> String {
        #"{"type":"error","code":"\#(code)","message":"this process may not use the agent socket"}"#
    }

    static func opened(_ id: String, _ conversation: String, state: String = "idle", pending: String = "") -> String {
        #"{"type":"opened","reply_to":"\#(id)","conversation_id":"\#(conversation)","state":"\#(state)","#
            + #""pending_tool_calls":[\#(pending)]}"#
    }

    static func accepted(_ id: String, _ turn: String, duplicate: Bool = false) -> String {
        #"{"type":"accepted","reply_to":"\#(id)","turn_id":"\#(turn)","duplicate":\#(duplicate)}"#
    }

    static func toolResultOK(_ id: String, duplicate: Bool = false) -> String {
        #"{"type":"tool_result_ok","reply_to":"\#(id)","duplicate":\#(duplicate)}"#
    }

    static func error(_ id: String, _ code: String) -> String {
        #"{"type":"error","reply_to":"\#(id)","code":"\#(code)","message":"refused"}"#
    }

    static func turnStarted(_ conversation: String, _ turn: String) -> String {
        #"{"type":"turn_started","conversation_id":"\#(conversation)","turn_id":"\#(turn)","round":1}"#
    }

    /// A provider message object; `blocks` are content block JSON texts, spliced as written.
    static func message(_ blocks: [String], stop: String, usage: String? = nil) -> String {
        // Each distinct message gets its own id, as the provider's do (`resync` tells messages apart by id).
        let id = "msg_" + String(UInt(bitPattern: (blocks.joined() + stop).hashValue), radix: 16)
        return #"{"id":"\#(id)","type":"message","role":"assistant","model":"claude-opus-5-5","content":["#
            + blocks.joined(separator: ",") + #"],"stop_reason":"\#(stop)""#
            + (usage.map { #","usage":\#($0)"# } ?? "") + "}"
    }

    static func assistant(_ conversation: String, _ turn: String, _ blocks: [String], stop: String) -> String {
        #"{"type":"assistant_message","conversation_id":"\#(conversation)","turn_id":"\#(turn)","round":1,"#
            + #""message":\#(message(blocks, stop: stop)),"usage":{"input_tokens":10,"output_tokens":5},"#
            + #""stop_reason":"\#(stop)"}"#
    }

    /// The `text_delta` the host sends after an assistant message with text.
    static func textDelta(_ conversation: String, _ turn: String, _ text: String) -> String {
        #"{"type":"text_delta","conversation_id":"\#(conversation)","turn_id":"\#(turn)","text":"\#(text)"}"#
    }

    static func turnFailed(_ conversation: String, _ turn: String, _ code: String) -> String {
        #"{"type":"turn_failed","conversation_id":"\#(conversation)","turn_id":"\#(turn)","code":"\#(code)","#
            + #""message":"failed"}"#
    }

    /// `history` with one turn; `messages` are provider message objects.
    static func history(_ id: String, turn: String, state: String = "done", _ messages: [String]) -> String {
        #"{"type":"history","reply_to":"\#(id)","turns":[{"turn_id":"\#(turn)","request_id":"req-1","#
            + #""state":"\#(state)","assistant":[\#(messages.joined(separator: ","))]}]}"#
    }

    static func cancelled(_ id: String) -> String {
        #"{"type":"cancelled","reply_to":"\#(id)","state":"idle"}"#
    }

    static func deleted(_ id: String) -> String {
        #"{"type":"deleted","reply_to":"\#(id)"}"#
    }

    static func deletedAll(_ id: String, count: Int) -> String {
        #"{"type":"deleted","reply_to":"\#(id)","count":\#(count)}"#
    }

    /// A pending call as `opened.pending_tool_calls` lists it.
    static func pending(_ call: String, _ name: String, input: String, park: String) -> String {
        #"{"turn_id":"t1","call_id":"\#(call)","name":"\#(name)","input":\#(input),"park_token":"\#(park)"}"#
    }

    static func toolCall(
        _ call: String, _ name: String, input: String, park: String, in conversation: String = "c1", turn: String = "t1"
    ) -> String {
        #"{"type":"tool_call","conversation_id":"\#(conversation)","turn_id":"\#(turn)","call_id":"\#(call)","#
            + #""name":"\#(name)","input":\#(input),"park_token":"\#(park)"}"#
    }

    static func turnFinished(_ conversation: String, _ turn: String) -> String {
        #"{"type":"turn_finished","conversation_id":"\#(conversation)","turn_id":"\#(turn)","stop_reason":"end_turn","#
            + #""rounds":1,"usage":{"input_tokens":20,"output_tokens":10}}"#
    }

    static func text(_ text: String) -> String { #"{"type":"text","text":"\#(text)"}"# }
}
