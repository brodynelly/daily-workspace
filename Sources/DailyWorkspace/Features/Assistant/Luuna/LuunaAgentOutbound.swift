import DailyCore
import Foundation

/// A client message of Luuna's agent protocol v1 (`docs/AGENT-RUNTIME.md` › Luuna engine). `encoded(id:)` renders
/// it deterministically with `OrderedJSON`, so the same open is the same bytes and Luuna's context fingerprint
/// (system + tools + model) only changes when they do. Raw content blocks are spliced unchanged.
enum LuunaAgentOutbound {
    case hello(token: String, sealKey: Data, clientVersion: String)
    case open(LuunaAgentOpen)
    case submit(conversationID: String, requestID: String, content: [Data])
    case toolResult(conversationID: String, callID: String, parkToken: String, content: String, isError: Bool)
    /// `keepPartial` (amendment A4) keeps the turn's completed tool rounds in Luuna's replay; without it the whole
    /// turn is dropped from replay, as the app drops it from the transcript.
    case cancel(conversationID: String, keepPartial: Bool = false)
    /// `turnID` (A12) asks for that turn only, which keeps the reply within the line cap.
    case history(conversationID: String, turnID: String? = nil)
    case delete(conversationID: String)
    /// Amendment A11: delete every conversation of this app's profile except `keep`, including copies from earlier
    /// launches whose ids the app never kept.
    case deleteAll(keep: [String])

    static let protocolVersion = 1
    static let clientName = "daily-workspace"

    var type: String {
        switch self {
        case .hello: return "hello"
        case .open: return "open"
        case .submit: return "submit"
        case .toolResult: return "tool_result"
        case .cancel: return "cancel"
        case .history: return "history"
        case .delete: return "delete"
        case .deleteAll: return "delete_all"
        }
    }

    /// One compact JSON object (no newline; `JSONLFramer.frame` adds it).
    func encoded(id: String) -> Data {
        var members: [(String, OrderedJSON)] = [("type", .string(type)), ("id", .string(id))]
        members += fields
        return OrderedJSON.object(members).encoded()
    }

    private var fields: [(String, OrderedJSON)] {
        switch self {
        case .hello(let token, let sealKey, let version):
            return [
                ("token", .string(token)), ("protocol", .int(Self.protocolVersion)),
                ("seal_key", .string(sealKey.base64EncodedString())),
                ("client", .object([("name", .string(Self.clientName)), ("version", .string(version))])),
            ]
        case .open(let open): return open.fields
        case .submit(let conversationID, let requestID, let content):
            return [
                ("conversation_id", .string(conversationID)), ("request_id", .string(requestID)),
                ("content", .array(content.map { .raw($0) })),
            ]
        case .toolResult(let conversationID, let callID, let parkToken, let content, let isError):
            return [
                ("conversation_id", .string(conversationID)), ("call_id", .string(callID)),
                ("park_token", .string(parkToken)), ("content", .string(content)), ("is_error", .bool(isError)),
            ]
        case .cancel(let conversationID, let keepPartial):
            var members: [(String, OrderedJSON)] = [("conversation_id", .string(conversationID))]
            if keepPartial { members.append(("keep_partial", .bool(true))) }
            return members
        case .history(let conversationID, let turnID):
            var members: [(String, OrderedJSON)] = [("conversation_id", .string(conversationID))]
            if let turnID { members.append(("turn_id", .string(turnID))) }
            return members
        case .delete(let conversationID):
            return [("conversation_id", .string(conversationID))]
        case .deleteAll(let keep):
            return [("keep", .array(keep.map { .string($0) }))]
        }
    }
}

/// `open`: start a conversation (no `conversationID`) or re-bind to one.
struct LuunaAgentOpen {
    var conversationID: String?
    var system: String
    /// `{name, description, input_schema}` per tool, sorted by name.
    var tools: [OrderedJSON]
    var model: String
    /// Amendment A13: `openrouter` is sent as `provider`; Anthropic is the host's default and is left out, so an
    /// Anthropic `open` is the same bytes as before.
    var provider: AssistantProvider = .anthropic
    var maxOutputTokens: Int
    var effort: AgentEffort
    /// Settings' tool round limit (amendment A1); Luuna clamps it to its profile's limit. Not part of Luuna's context
    /// fingerprint, so changing it never forks a conversation.
    var maxToolRounds: Int?

    fileprivate var fields: [(String, OrderedJSON)] {
        var members: [(String, OrderedJSON)] = []
        if let conversationID { members.append(("conversation_id", .string(conversationID))) }
        members += [("system", .string(system)), ("tools", .array(tools)), ("model", .string(model))]
        if provider == .openRouter {
            // No effort or thinking: Claude-only controls, left out as the local OpenRouter client does.
            members += [("provider", .string("openrouter")), ("max_output_tokens", .int(maxOutputTokens))]
        } else {
            members += [
                ("max_output_tokens", .int(maxOutputTokens)), ("effort", .string(effort.rawValue)),
                ("thinking", .object([("type", .string("adaptive"))])),
            ]
        }
        if let maxToolRounds { members.append(("max_tool_rounds", .int(maxToolRounds))) }
        return members
    }

    /// The system prompt as one string: the text of each system block, in order.
    static func systemText(_ blocks: [OrderedJSON]) -> String {
        blocks.compactMap { block -> String? in
            guard case .object(let members) = block else { return nil }
            let texts = members.compactMap { key, value -> String? in
                guard key == "text", case .string(let text) = value else { return nil }
                return text
            }
            return texts.first
        }.joined(separator: "\n\n")
    }

    /// A tool definition reduced to the protocol's three fields, in the definition's own order.
    static func wireTool(_ definition: OrderedJSON) -> OrderedJSON {
        guard case .object(let members) = definition else { return definition }
        return .object(members.filter { ["name", "description", "input_schema"].contains($0.0) })
    }
}
