import Foundation

/// Reads usage from Claude Code transcripts (`~/.claude/projects/**/*.jsonl`, subagent files included).
///
/// - One response is written over several lines with identical usage, and resumed or forked sessions
///   copy earlier responses; both are deduplicated by keying every row on `message.id` per agent.
/// - Subagent lines carry the parent `sessionId` plus `isSidechain`/`agentId`, so their usage counts
///   toward the parent session.
/// - Only usage numbers and identifiers are read; message content is never kept.
public struct ClaudeTranscriptParser: LogParser {
    public static let format = "claude-transcript"
    public static let parserVersion = 1
    private static let assistantMarker: StaticString = "\"assistant\""
    private static let usageMarker: StaticString = "\"usage\""

    private let path: String
    private var describedSessions: Set<String> = []
    private var lastModel: [String: String] = [:]

    public init(path: String, context: String?) { self.path = path }

    public var context: String? { nil }

    public mutating func consume(_ line: Data, into chunk: inout LogChunk) {
        guard line.containsBytes(Self.assistantMarker.bytes), line.containsBytes(Self.usageMarker.bytes),
            let object = JSONValues.object(line), JSONValues.string(object["type"]) == "assistant",
            let message = JSONValues.dictionary(object["message"]),
            let usage = JSONValues.dictionary(message["usage"]),
            let sessionID = JSONValues.string(object["sessionId"]) ?? JSONValues.string(object["session_id"]),
            let model = JSONValues.string(message["model"]), !model.hasPrefix("<")
        else { return }
        let responseKey: String
        if let id = JSONValues.string(message["id"]) {
            responseKey = "msg:" + id
        } else if let request = JSONValues.string(object["requestId"]) {
            responseKey = "req:" + request
        } else {
            return
        }
        let record = UsageRecord(
            agent: .claude, responseKey: responseKey, sessionID: sessionID,
            isSidechain: JSONValues.bool(object["isSidechain"]), subagentID: JSONValues.string(object["agentId"]),
            provider: "anthropic", model: model,
            timestampMs: JSONValues.string(object["timestamp"]).flatMap(Timestamp.milliseconds(iso:)) ?? 0,
            usage: Self.tokens(usage), speed: JSONValues.string(usage["speed"]),
            tier: JSONValues.string(usage["service_tier"]))
        chunk.records.append(record)
        describe(object, record: record, into: &chunk)
    }

    public mutating func finish(into chunk: inout LogChunk) {
        for (sessionID, model) in lastModel {
            var patch = SessionPatch(agent: .claude, sessionID: sessionID, stateSource: "log", stateAtMicros: 0)
            patch.model = model
            chunk.patches.append(patch)
        }
        lastModel.removeAll()
    }

    private mutating func describe(_ object: [String: Any], record: UsageRecord, into chunk: inout LogChunk) {
        if !record.isSidechain { lastModel[record.sessionID] = record.model }
        guard describedSessions.insert(record.sessionID).inserted else { return }
        var patch = SessionPatch(agent: .claude, sessionID: record.sessionID, stateSource: "log", stateAtMicros: 0)
        patch.cwd = JSONValues.string(object["cwd"])
        patch.origin = JSONValues.string(object["entrypoint"])
        patch.startedMs = record.timestampMs > 0 ? record.timestampMs : nil
        if !record.isSidechain { patch.transcriptPath = path }
        switch patch.origin {
        case "claude-desktop": patch.surface = .claudeDesktop
        case "sdk-cli": patch.surface = .headless
        default: break
        }
        chunk.patches.append(patch)
    }

    /// Claude's `input_tokens` excludes cache reads and writes; `output_tokens` includes thinking.
    static func tokens(_ usage: [String: Any]) -> TokenUsage {
        let written = JSONValues.int(usage["cache_creation_input_tokens"])
        var short = written
        var long: Int64 = 0
        if let split = JSONValues.dictionary(usage["cache_creation"]) {
            let fiveMinute = JSONValues.int(split["ephemeral_5m_input_tokens"])
            long = JSONValues.int(split["ephemeral_1h_input_tokens"])
            short = max(fiveMinute, written - long)
        }
        let details = JSONValues.dictionary(usage["output_tokens_details"])
        return TokenUsage(
            input: JSONValues.int(usage["input_tokens"]), cacheRead: JSONValues.int(usage["cache_read_input_tokens"]),
            cacheWriteShort: short, cacheWriteLong: long, output: JSONValues.int(usage["output_tokens"]),
            reasoning: JSONValues.int(details?["thinking_tokens"]))
    }
}

/// A parser for one agent log format. Instances live for one file scan; `context` carries what must
/// survive to the next scan of the same file.
public protocol LogParser {
    static var format: String { get }
    static var parserVersion: Int { get }
    init(path: String, context: String?)
    var context: String? { get }
    mutating func consume(_ line: Data, into chunk: inout LogChunk)
    mutating func finish(into chunk: inout LogChunk)
}
