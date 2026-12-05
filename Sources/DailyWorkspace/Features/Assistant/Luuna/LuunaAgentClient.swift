import DailyCore
import Foundation

/// Request ids and reply correlation over one agent-socket connection. A reply is matched by `reply_to`; events
/// that arrive while a reply is awaited are queued for `nextEvent()`, in order. One caller at a time (the engine's
/// run, on the main actor).
@MainActor
final class LuunaAgentClient {
    let connection: any LuunaAgentConnection
    private var sent = 0
    private var events: [LuunaAgentEvent] = []

    init(connection: any LuunaAgentConnection) {
        self.connection = connection
    }

    /// Send `message` and wait for its reply. An `error` reply is returned, not thrown, so the caller can tell
    /// codes apart. Throws `LuunaAgentLinkError` when the stream ends or breaks, or on an `error` that answers no
    /// request.
    func request(_ message: LuunaAgentOutbound) async throws -> LuunaAgentReply {
        let id = try await send(message)
        while true {
            switch try await nextLine() {
            case .reply(let to, let reply) where to == id: return reply
            case .reply, .unknown: continue  // a late reply to an abandoned request, or a type from a newer host
            case .event(let event): events.append(event)
            case .unsolicitedError(let code): throw Self.unsolicited(code)
            }
        }
    }

    /// Send without waiting for the reply (a `cancel` on the way out). Returns the message id.
    @discardableResult
    func send(_ message: LuunaAgentOutbound) async throws -> String {
        sent += 1
        let id = "dw-\(sent)"
        try await connection.send(message.encoded(id: id))
        return id
    }

    /// The next server event: queued ones first. Replies to nothing pending are skipped.
    func nextEvent() async throws -> LuunaAgentEvent {
        if !events.isEmpty { return events.removeFirst() }
        while true {
            switch try await nextLine() {
            case .event(let event): return event
            case .unsolicitedError(let code): throw Self.unsolicited(code)
            case .reply, .unknown: continue
            }
        }
    }

    /// Put events back at the front of the queue (tool calls re-sent in `opened.pending_tool_calls`).
    func enqueueFirst(_ pending: [LuunaAgentEvent]) {
        events = pending + events
    }

    func close() {
        connection.close()
    }

    /// An `error` that answers no request. `unauthorized` is the host's peer check refusing this process before
    /// `hello` (the socket belongs to another user); anything else means the host could not read a line we sent.
    private static func unsolicited(_ code: String) -> LuunaAgentLinkError {
        code == "unauthorized" ? .refused : .malformed
    }

    private func nextLine() async throws -> LuunaAgentInbound {
        guard let line = try await connection.receive() else { throw LuunaAgentLinkError.dropped }
        do {
            return try LuunaAgentInbound(line: line)
        } catch {
            throw LuunaAgentLinkError.malformed
        }
    }
}
