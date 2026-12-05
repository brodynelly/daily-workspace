import Foundation

// Native Atlas (memory), Beacon (prompts) and intent projections returned by `lu … --json`. As with the board
// models, every native key is kept (including keys this build does not model), required keys are enforced, and a
// malformed record fails the read instead of turning into an empty one. Scopes, kinds, statuses and relations are
// the runtime's own words: the app shows them verbatim and never derives one from another.

/// One element of `lu memory <project> --json` (Atlas, `MemoryRecord` in the TypeScript client). The read is made
/// without `--include-user`, so private user memory is never requested.
public struct LuunaMemoryRecord: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    /// `project`, `process` or `user` today; kept as the runtime's word.
    public let scope: LuunaNativeValue
    public let content: String
    public let provenance: String
    public let hash: String
    public let createdAt: String?
    public let rawFields: [String: JSONValue]

    public init(from decoder: Decoder) throws {
        let fields = try LuunaRecordFields(from: decoder)
        id = try fields.string("id")
        scope = LuunaNativeValue(rawValue: try fields.string("scope"))
        content = try fields.string("content")
        provenance = try fields.string("provenance")
        hash = try fields.string("hash")
        createdAt = try fields.optionalString("created_at")
        rawFields = fields.values
    }

    public func encode(to encoder: Encoder) throws { try rawFields.encode(to: encoder) }
}

/// One element of `lu prompts <project> --json` (Beacon, `PromptRecord`): a prompt name at one version.
public struct LuunaPromptRecord: Codable, Equatable, Sendable, Identifiable {
    public let name: String
    public let version: Int
    public let hash: String?
    public let rawFields: [String: JSONValue]

    /// A name can appear at several versions, so the identity is both.
    public var id: String { "\(name)@\(version)" }

    public init(from decoder: Decoder) throws {
        let fields = try LuunaRecordFields(from: decoder)
        name = try fields.string("name")
        version = try fields.int("version")
        hash = try fields.optionalString("hash")
        rawFields = fields.values
    }

    public func encode(to encoder: Encoder) throws { try rawFields.encode(to: encoder) }
}

/// `lu intent-show <project> --json` (`IntentView`): accepted intent as nodes and edges, with the project's intent
/// settings.
public struct LuunaIntentView: Codable, Equatable, Sendable {
    /// The settings object as the runtime sent it, in key order for display.
    public let settings: [String: JSONValue]
    public let nodes: [LuunaIntentNode]
    public let edges: [LuunaIntentEdge]
    public let rawFields: [String: JSONValue]

    public init(from decoder: Decoder) throws {
        let fields = try LuunaRecordFields(from: decoder)
        settings = try fields.object("settings").values
        nodes = try fields.objects("nodes").map(LuunaIntentNode.init)
        edges = try fields.objects("edges").map(LuunaIntentEdge.init)
        rawFields = fields.values
    }

    public func encode(to encoder: Encoder) throws { try rawFields.encode(to: encoder) }
}

/// An accepted intent node (`IntentNode`). `status` is the node's own native status.
public struct LuunaIntentNode: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let kind: LuunaNativeValue
    public let slug: String
    public let status: LuunaNativeValue
    public let author: String
    public let createdAt: String
    public let decidedBy: String?
    public let rawFields: [String: JSONValue]

    init(_ fields: LuunaRecordFields) throws {
        id = try fields.string("id")
        kind = LuunaNativeValue(rawValue: try fields.string("kind"))
        slug = try fields.string("slug")
        status = LuunaNativeValue(rawValue: try fields.string("status"))
        author = try fields.string("author")
        createdAt = try fields.string("createdAt")
        decidedBy = try fields.optionalString("decidedBy")
        rawFields = fields.values
    }

    public init(from decoder: Decoder) throws { try self.init(LuunaRecordFields(from: decoder)) }
    public func encode(to encoder: Encoder) throws { try rawFields.encode(to: encoder) }
}

/// An accepted intent edge (`IntentEdge`) from one node to another, with the runtime's relation word.
public struct LuunaIntentEdge: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let from: String
    public let to: String
    public let rel: LuunaNativeValue
    public let by: String?
    public let createdAt: String?
    public let rawFields: [String: JSONValue]

    init(_ fields: LuunaRecordFields) throws {
        id = try fields.string("id")
        from = try fields.string("from")
        to = try fields.string("to")
        rel = LuunaNativeValue(rawValue: try fields.string("rel"))
        by = try fields.optionalString("by")
        createdAt = try fields.optionalString("createdAt")
        rawFields = fields.values
    }

    public init(from decoder: Decoder) throws { try self.init(LuunaRecordFields(from: decoder)) }
    public func encode(to encoder: Encoder) throws { try rawFields.encode(to: encoder) }
}

/// One element of `lu intent-proposals <project> --json` (`IntentProposal`): a pending change only a person can
/// accept. The app lists it; it never accepts or rejects one.
public struct LuunaIntentProposal: Codable, Equatable, Sendable, Identifiable {
    public struct Cite: Equatable, Sendable {
        public let node: String
        public let quote: String

        public init(node: String, quote: String) {
            self.node = node
            self.quote = quote
        }
    }

    public let id: String
    public let kind: LuunaNativeValue
    public let from: String?
    public let to: String?
    public let rel: LuunaNativeValue?
    public let reason: String?
    public let cites: [Cite]
    public let by: String
    public let status: LuunaNativeValue
    public let createdAt: String
    public let rawFields: [String: JSONValue]

    public init(from decoder: Decoder) throws {
        let fields = try LuunaRecordFields(from: decoder)
        id = try fields.string("id")
        kind = LuunaNativeValue(rawValue: try fields.string("kind"))
        from = try fields.optionalString("from")
        to = try fields.optionalString("to")
        rel = try fields.optionalString("rel").map(LuunaNativeValue.init(rawValue:))
        reason = try fields.optionalString("reason")
        cites = try fields.optionalObjects("cites").map { cite in
            Cite(node: try cite.string("node"), quote: try cite.string("quote"))
        }
        by = try fields.string("by")
        status = LuunaNativeValue(rawValue: try fields.string("status"))
        createdAt = try fields.string("createdAt")
        rawFields = fields.values
    }

    public func encode(to encoder: Encoder) throws { try rawFields.encode(to: encoder) }
}

extension LuunaTicketRecord {
    /// The ticket's native priority, when the runtime supplies one (a number or a word), shown verbatim.
    public var nativePriority: String? {
        switch rawFields["priority"] {
        case .string(let word)?: return word.isEmpty ? nil : word
        case .number(let value)?:
            return Int(exactly: value).map(String.init) ?? String(value)
        default: return nil
        }
    }

    /// The ticket's native labels, when the runtime supplies them.
    public var nativeLabels: [String] {
        rawFields["labels"]?.stringArray?.filter { !$0.isEmpty } ?? []
    }
}
