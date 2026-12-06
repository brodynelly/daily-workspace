import CoreFoundation
import Foundation

/// `lu agent socket --json`: where Luuna's agent host listens.
public struct LuunaAgentSocket: Decodable, Equatable, Sendable {
    public let socket: String

    public init(socket: String) {
        self.socket = socket
    }

    /// An absolute path short enough for a Unix socket address (`sun_path` holds 104 bytes on macOS).
    public var isUsable: Bool {
        socket.hasPrefix("/") && !socket.contains("\u{0}") && socket.utf8.count < 104
    }
}

/// A client tool call the host parked for the app to run (`tool_call`, or an entry of `opened.pending_tool_calls`).
public struct LuunaAgentToolCall: Equatable, Sendable {
    public let conversationID: String
    public let turnID: String?
    /// The provider's `tool_use.id`. A call is run at most once per conversation, keyed by this.
    public let callID: String
    public let name: String
    /// The tool input JSON exactly as received.
    public let input: Data
    public let parkToken: String
}

/// One model response, as Luuna committed it.
public struct LuunaAgentAssistantMessage: Equatable, Sendable {
    public let conversationID: String
    public let turnID: String
    public let round: Int
    /// The provider's assistant message object, byte-for-byte.
    public let message: Data
    /// Each content block of `message`, cut from it unchanged, in order.
    public let content: [Data]
    public let model: String?
    public let stopReason: String?
    /// `stop_details.category` of a refusal, when the provider gave one.
    public let stopCategory: String?
    /// Token counts (`input_tokens`, `output_tokens`, `cache_creation_input_tokens`, `cache_read_input_tokens`).
    public let usage: [String: Int]
}

/// One turn of `history`: its assistant messages as committed (raw), for resynchronizing after a reconnect.
public struct LuunaAgentHistoryTurn: Equatable, Sendable {
    public let turnID: String
    public let requestID: String?
    public let state: String?
    /// Raw assistant message objects, oldest first.
    public let assistant: [Data]
}

/// A server-pushed event. Events carry `conversation_id` and never `reply_to`.
public enum LuunaAgentEvent: Equatable, Sendable {
    case turnStarted(conversationID: String, turnID: String, round: Int)
    case textDelta(conversationID: String, turnID: String, text: String)
    case assistantMessage(LuunaAgentAssistantMessage)
    case toolCall(LuunaAgentToolCall)
    case turnFinished(conversationID: String, turnID: String, stopReason: String?, rounds: Int, usage: [String: Int])
    /// `message` is never read: only the code reaches the app.
    case turnFailed(conversationID: String, turnID: String, code: String)
}

/// A direct response to a client message.
public enum LuunaAgentReply: Equatable, Sendable {
    /// `providers` (amendment A13) is nil from a host that predates OpenRouter.
    case helloOK(profile: String, protocolVersion: Int, models: [String], providers: [String]? = nil)
    case opened(conversationID: String, state: String, pendingToolCalls: [LuunaAgentToolCall])
    case accepted(turnID: String, duplicate: Bool)
    case toolResultOK(duplicate: Bool)
    /// The affected turn is absent when the conversation was already idle.
    case cancelled(state: String, turnID: String? = nil, turnState: String? = nil)
    case history(turns: [LuunaAgentHistoryTurn])
    case deleted
    /// One of the protocol's error codes. The server's message is never read: it could echo content.
    case error(code: String)
}

/// One line from the agent socket.
public enum LuunaAgentInbound: Equatable, Sendable {
    case reply(to: String, LuunaAgentReply)
    case event(LuunaAgentEvent)
    /// An `error` that answers no request (for example a line the server could not parse).
    case unsolicitedError(code: String)
    /// A well-formed message of a type this client does not know; ignored, as the protocol asks.
    case unknown(type: String)

    public enum Failure: Error, Equatable, Sendable {
        /// Not a JSON object, or a known type without its required fields.
        case malformed
    }

    public init(line: Data) throws {
        guard let object = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
            let type = object["type"] as? String, let raw = RawJSON.members(of: line)
        else { throw Failure.malformed }
        let fields = Fields(object: object, raw: raw)
        if let replyTo = object["reply_to"] as? String {
            guard let reply = try Self.parseReply(type, fields) else {
                self = .unknown(type: type)
                return
            }
            self = .reply(to: replyTo, reply)
        } else if type == "error" {
            self = .unsolicitedError(code: try fields.string("code"))
        } else if let event = try Self.parseEvent(type, fields) {
            self = .event(event)
        } else {
            self = .unknown(type: type)
        }
    }

    private static func parseReply(_ type: String, _ fields: Fields) throws -> LuunaAgentReply? {
        switch type {
        case "hello_ok":
            return .helloOK(
                profile: try fields.string("profile"), protocolVersion: fields.int("protocol") ?? 0,
                models: fields.object["models"] as? [String] ?? [],
                providers: fields.object["providers"] as? [String])
        case "opened":
            let conversationID = try fields.string("conversation_id")
            let pending = try fields.rawArray("pending_tool_calls").map {
                try toolCall(Fields.parse($0), conversationID: conversationID)
            }
            return .opened(
                conversationID: conversationID, state: fields.object["state"] as? String ?? "",
                pendingToolCalls: pending)
        case "accepted":
            return .accepted(turnID: try fields.string("turn_id"), duplicate: fields.bool("duplicate"))
        case "tool_result_ok": return .toolResultOK(duplicate: fields.bool("duplicate"))
        case "cancelled":
            return .cancelled(
                state: fields.object["state"] as? String ?? "", turnID: fields.object["turn_id"] as? String,
                turnState: fields.object["turn_state"] as? String)
        case "history": return .history(turns: try fields.rawArray("turns").map { try historyTurn(Fields.parse($0)) })
        case "deleted": return .deleted
        case "error": return .error(code: try fields.string("code"))
        default: return nil
        }
    }

    private static func parseEvent(_ type: String, _ fields: Fields) throws -> LuunaAgentEvent? {
        switch type {
        case "turn_started":
            return .turnStarted(
                conversationID: try fields.string("conversation_id"), turnID: try fields.string("turn_id"),
                round: fields.int("round") ?? 0)
        case "text_delta":
            return .textDelta(
                conversationID: try fields.string("conversation_id"), turnID: try fields.string("turn_id"),
                text: fields.object["text"] as? String ?? "")
        case "assistant_message": return .assistantMessage(try assistantMessage(fields))
        case "tool_call": return .toolCall(try toolCall(fields, conversationID: nil))
        case "turn_finished":
            return .turnFinished(
                conversationID: try fields.string("conversation_id"), turnID: try fields.string("turn_id"),
                stopReason: fields.object["stop_reason"] as? String, rounds: fields.int("rounds") ?? 0,
                usage: Fields.counts(fields.object["usage"]))
        case "turn_failed":
            return .turnFailed(
                conversationID: try fields.string("conversation_id"), turnID: try fields.string("turn_id"),
                code: try fields.string("code"))
        default: return nil
        }
    }

    private static func assistantMessage(_ fields: Fields) throws -> LuunaAgentAssistantMessage {
        guard let message = fields.raw["message"], let messageFields = RawJSON.members(of: message),
            let contentBytes = messageFields["content"], let content = RawJSON.elements(of: contentBytes),
            let object = fields.object["message"] as? [String: Any]
        else { throw Failure.malformed }
        let usage = fields.object["usage"] ?? object["usage"]
        return LuunaAgentAssistantMessage(
            conversationID: try fields.string("conversation_id"), turnID: try fields.string("turn_id"),
            round: fields.int("round") ?? 0, message: message, content: content, model: object["model"] as? String,
            stopReason: fields.object["stop_reason"] as? String ?? object["stop_reason"] as? String,
            stopCategory: (object["stop_details"] as? [String: Any])?["category"] as? String,
            usage: Fields.counts(usage))
    }

    private static func toolCall(_ fields: Fields, conversationID: String?) throws -> LuunaAgentToolCall {
        guard let input = fields.raw["input"] else { throw Failure.malformed }
        let conversation = fields.object["conversation_id"] as? String ?? conversationID
        guard let conversation else { throw Failure.malformed }
        return LuunaAgentToolCall(
            conversationID: conversation, turnID: fields.object["turn_id"] as? String,
            callID: try fields.string("call_id"), name: try fields.string("name"), input: input,
            parkToken: try fields.string("park_token"))
    }

    private static func historyTurn(_ fields: Fields) throws -> LuunaAgentHistoryTurn {
        LuunaAgentHistoryTurn(
            turnID: try fields.string("turn_id"), requestID: fields.object["request_id"] as? String,
            state: fields.object["state"] as? String, assistant: try fields.rawArray("assistant"))
    }

    /// One message's members, both parsed and as raw bytes.
    private struct Fields {
        let object: [String: Any]
        let raw: [String: Data]

        static func parse(_ line: Data) throws -> Fields {
            guard let object = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
                let raw = RawJSON.members(of: line)
            else { throw Failure.malformed }
            return Fields(object: object, raw: raw)
        }

        func string(_ key: String) throws -> String {
            guard let value = object[key] as? String, !value.isEmpty else { throw Failure.malformed }
            return value
        }

        func int(_ key: String) -> Int? { Self.count(object[key]) }

        func bool(_ key: String) -> Bool { (object[key] as? NSNumber)?.boolValue ?? false }

        /// The raw elements of an array member; an absent member is an empty array.
        func rawArray(_ key: String) throws -> [Data] {
            guard let bytes = raw[key] else { return [] }
            guard let elements = RawJSON.elements(of: bytes) else { throw Failure.malformed }
            return elements
        }

        /// The whole-number members of a `usage` object.
        static func counts(_ value: Any?) -> [String: Int] {
            guard let usage = value as? [String: Any] else { return [:] }
            return usage.compactMapValues { count($0) }
        }

        private static func count(_ value: Any?) -> Int? {
            guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
            return number.intValue
        }
    }
}
