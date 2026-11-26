import Foundation

/// Reads usage from Pi (`~/.pi/agent/sessions`) and omp (`~/.omp/agent/sessions`) session files.
/// Both record cost themselves. `input` excludes cache reads and writes, and
/// `totalTokens == input + output + cacheRead + cacheWrite` (checked on this Mac's files).
/// omp also writes `model_usage` entries for side calls (titles, summaries), counted as sidechain usage.
public struct PiSessionParser: LogParser {
    public static let format = "pi-session"
    public static let parserVersion = 1
    private static let markers: [[UInt8]] = ["\"session\"", "\"usage\""].map { Array($0.utf8) }

    struct State: Codable, Equatable {
        var sessionID: String?
    }

    private let path: String
    private let agent: AgentKind
    private var state: State
    private var lastModel: String?

    public init(path: String, context: String?) {
        self.init(agent: .pi, path: path, context: context)
    }

    public init(agent: AgentKind, path: String, context: String?) {
        self.agent = agent
        self.path = path
        state = context.flatMap { try? JSONDecoder().decode(State.self, from: Data($0.utf8)) } ?? State()
    }

    public var context: String? {
        (try? JSONEncoder().encode(state)).flatMap { String(bytes: $0, encoding: .utf8) }
    }

    public mutating func consume(_ line: Data, into chunk: inout LogChunk) {
        guard Self.markers.contains(where: line.containsBytes), let object = JSONValues.object(line) else { return }
        let timestamp = JSONValues.string(object["timestamp"]).flatMap(Timestamp.milliseconds(iso:)) ?? 0
        switch JSONValues.string(object["type"]) {
        case "session": header(object, timestamp: timestamp, into: &chunk)
        case "message": message(object, timestamp: timestamp, into: &chunk)
        case "model_usage": sideCall(object, timestamp: timestamp, into: &chunk)
        default: break
        }
    }

    public mutating func finish(into chunk: inout LogChunk) {
        guard let sessionID = state.sessionID, let model = lastModel else { return }
        var patch = SessionPatch(agent: agent, sessionID: sessionID, stateSource: "log", stateAtMicros: 0)
        patch.model = model
        chunk.patches.append(patch)
        lastModel = nil
    }

    private mutating func header(_ object: [String: Any], timestamp: Int64, into chunk: inout LogChunk) {
        guard let sessionID = JSONValues.string(object["id"]) else { return }
        state.sessionID = sessionID
        var patch = SessionPatch(agent: agent, sessionID: sessionID, stateSource: "log", stateAtMicros: 0)
        patch.cwd = JSONValues.string(object["cwd"])
        patch.startedMs = timestamp > 0 ? timestamp : nil
        patch.transcriptPath = path
        chunk.patches.append(patch)
    }

    private mutating func message(_ object: [String: Any], timestamp: Int64, into chunk: inout LogChunk) {
        guard let sessionID = state.sessionID, let message = JSONValues.dictionary(object["message"]),
            JSONValues.string(message["role"]) == "assistant",
            let usage = JSONValues.dictionary(message["usage"]), let model = JSONValues.string(message["model"])
        else { return }
        let key: String
        if let response = JSONValues.string(message["responseId"]) {
            key = "resp:" + response
        } else if let entry = JSONValues.string(object["id"]) {
            key = "entry:\(sessionID):\(entry)"
        } else {
            return
        }
        chunk.records.append(
            record(key: key, sessionID: sessionID, source: message, usage: usage, timestamp: timestamp))
        lastModel = model
    }

    private mutating func sideCall(_ object: [String: Any], timestamp: Int64, into chunk: inout LogChunk) {
        guard let sessionID = state.sessionID, let entry = JSONValues.string(object["id"]),
            let usage = JSONValues.dictionary(object["usage"]), JSONValues.string(object["model"]) != nil
        else { return }
        var record = record(
            key: "entry:\(sessionID):\(entry)", sessionID: sessionID, source: object, usage: usage,
            timestamp: timestamp)
        record.isSidechain = true
        record.subagentID = JSONValues.string(object["purpose"]).map { "purpose:" + $0 }
        chunk.records.append(record)
    }

    /// `source` is the dictionary holding `provider`, `model` and `serviceTier` (the message, or the
    /// `model_usage` entry itself).
    private func record(
        key: String, sessionID: String, source: [String: Any], usage: [String: Any], timestamp: Int64
    ) -> UsageRecord {
        let reasoning = JSONValues.int(usage["reasoning"]) + JSONValues.int(usage["reasoningTokens"])
        let tokens = TokenUsage(
            input: JSONValues.int(usage["input"]), cacheRead: JSONValues.int(usage["cacheRead"]),
            cacheWriteShort: JSONValues.int(usage["cacheWrite"]), output: JSONValues.int(usage["output"]),
            reasoning: reasoning)
        let cost = JSONValues.dictionary(usage["cost"]).flatMap { JSONValues.double($0["total"]) }
        return UsageRecord(
            agent: agent, responseKey: key, sessionID: sessionID, provider: JSONValues.string(source["provider"]),
            model: JSONValues.string(source["model"]) ?? "unknown", timestampMs: timestamp, usage: tokens,
            tier: JSONValues.string(source["serviceTier"]), reportedCostUSD: cost)
    }
}

/// omp writes the same session format as Pi.
public struct OmpSessionParser: LogParser {
    public static let format = "omp-session"
    public static let parserVersion = PiSessionParser.parserVersion
    private var inner: PiSessionParser

    public init(path: String, context: String?) { inner = PiSessionParser(agent: .omp, path: path, context: context) }
    public var context: String? { inner.context }
    public mutating func consume(_ line: Data, into chunk: inout LogChunk) { inner.consume(line, into: &chunk) }
    public mutating func finish(into chunk: inout LogChunk) { inner.finish(into: &chunk) }
}
