import DailyCore
import Foundation

@testable import DailyWorkspace

/// An in-memory Luuna agent host. Every client message is recorded and answered with the lines `respond` returns
/// for it; a connection whose queue runs dry reads as closed, like a dropped socket.
final class FakeLuunaAgentHost: LuunaAgentConnecting, @unchecked Sendable {
    struct Message {
        let type: String
        let id: String
        let object: [String: Any]
        let raw: Data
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
        lock.withLock { opened += 1 }
        return FakeLuunaAgentConnection(host: self)
    }

    fileprivate func receive(_ data: Data) -> [Data] {
        let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        let message = Message(
            type: object["type"] as? String ?? "", id: object["id"] as? String ?? "", object: object, raw: data)
        lock.withLock { recorded.append(message) }
        return respond(message).map { Data($0.utf8) }
    }
}

final class FakeLuunaAgentConnection: LuunaAgentConnection, @unchecked Sendable {
    private let host: FakeLuunaAgentHost
    private let lock = NSLock()
    private var lines: [Data] = []
    private(set) var isClosed = false

    init(host: FakeLuunaAgentHost) {
        self.host = host
    }

    func send(_ message: Data) async throws {
        _ = try JSONLFramer.frame(message)
        let replies = host.receive(message)
        lock.withLock { lines += replies }
    }

    func receive() async throws -> Data? {
        try Task.checkCancellation()
        return lock.withLock { lines.isEmpty ? nil : lines.removeFirst() }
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

/// Server lines of protocol v1, as the host would send them.
enum HostLine {
    static func helloOK(_ id: String) -> String {
        #"{"type":"hello_ok","reply_to":"\#(id)","profile":"daily-workspace","protocol":1,"#
            + #""models":["claude-opus-5-5"]}"#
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

    /// `blocks` are content block JSON texts, spliced as written.
    static func assistant(_ conversation: String, _ turn: String, _ blocks: [String], stop: String) -> String {
        let message =
            #"{"id":"msg_1","type":"message","role":"assistant","model":"claude-opus-5-5","content":["#
            + blocks.joined(separator: ",") + #"],"stop_reason":"\#(stop)"}"#
        return #"{"type":"assistant_message","conversation_id":"\#(conversation)","turn_id":"\#(turn)","round":1,"#
            + #""message":\#(message),"usage":{"input_tokens":10,"output_tokens":5},"stop_reason":"\#(stop)"}"#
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
