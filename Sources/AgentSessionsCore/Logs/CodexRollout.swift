import Foundation

/// Reads usage and rate limits from Codex rollouts (`~/.codex/sessions/YYYY/MM/DD/rollout-*.jsonl`),
/// written by both the CLI and the desktop app.
///
/// - `token_usage_record` lines (one per response, keyed by `response_id`) are the source when present.
///   They carry no model, so the model comes from the turn's `turn_context`.
/// - Older rollouts only have cumulative `token_count` totals; their usage is the difference between
///   consecutive totals, keyed by the running total so a rescan produces the same keys.
/// - Codex counts cached and cache-write tokens inside `input_tokens` and reasoning inside
///   `output_tokens`; both are split out here.
public struct CodexRolloutParser: LogParser {
    public static let format = "codex-rollout"
    /// 2: records `model_context_window`.
    public static let parserVersion = 2
    private static let markers: [[UInt8]] = [
        "\"session_meta\"", "\"turn_context\"", "\"token_usage_record\"", "\"token_count\"",
    ].map { Array($0.utf8) }

    struct State: Codable, Equatable {
        var sessionID: String?
        var threadID: String?
        var currentModel: String?
        var turnModels: [String: String] = [:]
        var sawRecord = false
        var lastTotals: TokenUsage?
        var contextWindow: Int64?
    }

    private let path: String
    private var state: State

    public init(path: String, context: String?) {
        self.path = path
        state = context.flatMap { try? JSONDecoder().decode(State.self, from: Data($0.utf8)) } ?? State()
    }

    public var context: String? {
        (try? JSONEncoder().encode(state)).flatMap { String(bytes: $0, encoding: .utf8) }
    }

    public mutating func consume(_ line: Data, into chunk: inout LogChunk) {
        guard Self.markers.contains(where: line.containsBytes), let object = JSONValues.object(line),
            let payload = JSONValues.dictionary(object["payload"])
        else { return }
        let timestamp = JSONValues.string(object["timestamp"]).flatMap(Timestamp.milliseconds(iso:)) ?? 0
        switch JSONValues.string(object["type"]) {
        case "session_meta": sessionMeta(payload, timestamp: timestamp, into: &chunk)
        case "turn_context": turnContext(payload)
        case "token_usage_record": usageRecord(payload, timestamp: timestamp, into: &chunk)
        case "event_msg" where JSONValues.string(payload["type"]) == "token_count":
            tokenCount(payload, timestamp: timestamp, into: &chunk)
        default: break
        }
    }

    public mutating func finish(into chunk: inout LogChunk) {
        // A sub-thread's model is its own (its usage rows carry it), not the session's.
        guard let sessionID = state.sessionID, let model = state.currentModel,
            state.threadID == nil || state.threadID == sessionID
        else { return }
        var patch = SessionPatch(agent: .codex, sessionID: sessionID, stateSource: "log", stateAtMicros: 0)
        patch.model = model
        patch.contextWindow = state.contextWindow
        chunk.patches.append(patch)
    }

    private mutating func sessionMeta(_ payload: [String: Any], timestamp: Int64, into chunk: inout LogChunk) {
        let threadID = JSONValues.string(payload["id"])
        guard let sessionID = JSONValues.string(payload["session_id"]) ?? threadID else { return }
        state.sessionID = sessionID
        state.threadID = threadID
        var patch = SessionPatch(agent: .codex, sessionID: sessionID, stateSource: "log", stateAtMicros: 0)
        patch.cwd = JSONValues.string(payload["cwd"])
        patch.origin = JSONValues.string(payload["originator"])
        patch.startedMs = timestamp > 0 ? timestamp : nil
        patch.transcriptPath = path
        if patch.origin?.localizedCaseInsensitiveContains("desktop") == true { patch.surface = .codexDesktop }
        // Only the root thread describes the session; a sub-thread's file adds usage, not identity.
        if threadID == nil || threadID == sessionID { chunk.patches.append(patch) }
    }

    private mutating func turnContext(_ payload: [String: Any]) {
        guard let model = JSONValues.string(payload["model"]) else { return }
        state.currentModel = model
        if let turn = JSONValues.string(payload["turn_id"]) {
            if state.turnModels.count >= 256 { state.turnModels.removeAll() }
            state.turnModels[turn] = model
        }
    }

    private mutating func usageRecord(_ payload: [String: Any], timestamp: Int64, into chunk: inout LogChunk) {
        guard let response = JSONValues.string(payload["response_id"]),
            let usage = JSONValues.dictionary(payload["usage"]),
            let sessionID = JSONValues.string(payload["session_id"]) ?? state.sessionID
        else { return }
        state.sawRecord = true
        let thread = JSONValues.string(payload["thread_id"])
        let turn = JSONValues.string(payload["turn_id"])
        let model = turn.flatMap { state.turnModels[$0] } ?? state.currentModel ?? "unknown"
        chunk.records.append(
            UsageRecord(
                agent: .codex, responseKey: "resp:" + response, sessionID: sessionID,
                isSidechain: thread != nil && thread != sessionID, subagentID: thread == sessionID ? nil : thread,
                provider: "openai", model: model, timestampMs: timestamp, usage: Self.tokens(usage)))
    }

    private mutating func tokenCount(_ payload: [String: Any], timestamp: Int64, into chunk: inout LogChunk) {
        if let limits = JSONValues.dictionary(payload["rate_limits"]) {
            chunk.rateLimits += Self.rateLimits(limits, observedMs: timestamp)
        }
        let info = JSONValues.dictionary(payload["info"])
        if let window = JSONValues.optionalInt(info?["model_context_window"]), window > 0 {
            state.contextWindow = window
        }
        guard !state.sawRecord, let sessionID = state.sessionID, let info,
            let totals = JSONValues.dictionary(info["total_token_usage"])
        else { return }
        let current = Self.tokens(totals)
        let previous = state.lastTotals ?? TokenUsage()
        // Totals only grow; a repeated or smaller total adds nothing.
        guard current.total > previous.total else { return }
        state.lastTotals = current
        // A sub-thread shares the session ID, so its key carries the thread; the root thread's key is unchanged.
        let subagent = state.threadID.flatMap { $0 == sessionID ? nil : $0 }
        let scope = subagent.map { "\(sessionID):\($0)" } ?? sessionID
        let key = "tc:\(scope):\(current.total)"
        chunk.records.append(
            UsageRecord(
                agent: .codex, responseKey: key, sessionID: sessionID, isSidechain: subagent != nil,
                subagentID: subagent, provider: "openai", model: state.currentModel ?? "unknown",
                timestampMs: timestamp, usage: Self.difference(current, minus: previous)))
    }

    static func difference(_ lhs: TokenUsage, minus rhs: TokenUsage) -> TokenUsage {
        TokenUsage(
            input: lhs.input - rhs.input, cacheRead: lhs.cacheRead - rhs.cacheRead,
            cacheWriteShort: lhs.cacheWriteShort - rhs.cacheWriteShort,
            cacheWriteLong: lhs.cacheWriteLong - rhs.cacheWriteLong, output: lhs.output - rhs.output,
            reasoning: lhs.reasoning - rhs.reasoning)
    }

    /// `input_tokens` includes cached reads and cache writes; `output_tokens` includes reasoning.
    static func tokens(_ usage: [String: Any]) -> TokenUsage {
        let input = JSONValues.int(usage["input_tokens"])
        let cached = JSONValues.int(usage["cached_input_tokens"])
        let written = JSONValues.int(usage["cache_write_input_tokens"])
        return TokenUsage(
            input: input - cached - written, cacheRead: cached, cacheWriteShort: written,
            output: JSONValues.int(usage["output_tokens"]),
            reasoning: JSONValues.int(usage["reasoning_output_tokens"]))
    }

    static func rateLimits(_ limits: [String: Any], observedMs: Int64) -> [RateLimitSnapshot] {
        let limitID = JSONValues.string(limits["limit_id"]) ?? "codex"
        let plan = JSONValues.string(limits["plan_type"])
        return ["primary", "secondary"].compactMap { window in
            guard let entry = JSONValues.dictionary(limits[window]) else { return nil }
            let resets = JSONValues.optionalInt(entry["resets_at"]).map { $0 * 1000 }
            return RateLimitSnapshot(
                agent: .codex, limitID: limitID, window: window, observedMs: observedMs,
                usedFraction: JSONValues.double(entry["used_percent"]).map { $0 / 100 },
                windowMinutes: JSONValues.optionalInt(entry["window_minutes"]), resetsAtMs: resets, plan: plan)
        }
    }
}
