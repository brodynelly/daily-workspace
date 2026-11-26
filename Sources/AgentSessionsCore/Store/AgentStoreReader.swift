import Darwin
import Foundation

public enum AgentStoreReadError: Error, Equatable, Sendable {
    /// No database yet: `agentctl` has never run. Not "nothing to show".
    case uninitialized
    /// Written by a newer `agentctl` this reader can't read.
    case unsupported(String)
    /// Wrong owner, a symlink, or group/world-writable: refused rather than trusted.
    case unsafe(String)
    case failed(String)
}

/// A session row as stored, before liveness and terminal matching.
public struct StoredSession: Equatable, Sendable {
    public var agent: AgentKind
    public var sessionID: String
    public var hostKey: String?
    public var hostPID: Int32?
    public var hostStartMicros: Int64?
    public var hostCardinality: HostCardinality?
    public var hostExitedMs: Int64?
    public var parentSessionID: String?
    public var surface: Surface?
    public var origin: String?
    public var cwd: String?
    public var transcriptPath: String?
    public var model: String?
    public var contextWindow: Int64?
    public var state: SessionState
    public var nativeState: String?
    public var reason: String?
    public var stateSource: String?
    public var stateAtMicros: Int64
    public var startedMs: Int64?
    public var endedMs: Int64?
    public var endReason: String?
    public var location: [String: String]
    public var updatedMs: Int64

    public init(agent: AgentKind, sessionID: String, state: SessionState = .unknown, updatedMs: Int64 = 0) {
        self.agent = agent
        self.sessionID = sessionID
        self.state = state
        self.stateAtMicros = 0
        self.location = [:]
        self.updatedMs = updatedMs
    }
}

public struct AdapterHeartbeat: Equatable, Sendable {
    public var agent: AgentKind
    public var channel: String
    public var adapterVersion: String?
    public var lastEvent: String?
    public var lastEventMs: Int64?
    public var eventsTotal: Int64
    public var lastError: String?
}

/// Read-only access for the app and `agentctl list/usage/doctor`. Opens with `mode=ro`, checks the
/// file's owner and permissions first, and keeps every read short so writers' checkpoints never stall.
public final class AgentStoreReader {
    let database: SQLiteConnection

    public init(paths: AgentPaths) throws {
        let path = paths.database.path
        guard FileManager.default.fileExists(atPath: path) else { throw AgentStoreReadError.uninitialized }
        try Self.checkOwnership(path)
        do {
            database = try SQLiteConnection(path: path, readOnly: true)
            database.setBusyTimeout(milliseconds: 200)
            try AgentStoreSchema.checkReadable(database)
        } catch let error as AgentStoreSchemaError {
            throw AgentStoreReadError.unsupported(String(describing: error))
        } catch {
            throw AgentStoreReadError.failed(String(describing: error))
        }
    }

    static func checkOwnership(_ path: String) throws {
        var info = stat()
        guard lstat(path, &info) == 0 else { throw AgentStoreReadError.failed("stat") }
        guard (info.st_mode & S_IFMT) == S_IFREG else { throw AgentStoreReadError.unsafe("not a regular file") }
        guard info.st_uid == getuid() else { throw AgentStoreReadError.unsafe("owned by another user") }
        guard info.st_mode & (S_IWGRP | S_IWOTH) == 0 else { throw AgentStoreReadError.unsafe("writable by others") }
    }

    public var schemaVersion: Int { database.userVersion }

    /// Sessions updated at or after `sinceMs`, plus every session not yet ended.
    public func sessions(updatedSince sinceMs: Int64) throws -> [StoredSession] {
        try sessions(
            where: "s.updated_ms >= ? OR (s.state NOT IN ('ended', 'unknown') AND s.updated_ms >= ?)",
            [.int(sinceMs), .int(sinceMs - 7 * 86_400_000)])
    }

    /// One session, whatever its age.
    public func session(agent: AgentKind, sessionID: String) throws -> StoredSession? {
        try sessions(where: "s.agent = ? AND s.session_id = ?", [.text(agent.rawValue), .text(sessionID)]).first
    }

    private func sessions(where condition: String, _ values: [SQLiteValue]) throws -> [StoredSession] {
        // Schema 1 has no context_window column; a version-1 store stays readable.
        let contextColumn = database.userVersion >= 2 ? "s.context_window" : "NULL"
        let statement = try database.prepare(
            """
            SELECT s.agent, s.session_id, s.host_key, h.pid, h.start_us, h.cardinality, h.exited_ms,
                s.parent_session_id, s.surface, s.origin, s.cwd, s.transcript_path, s.model, s.state,
                s.native_state, s.reason, s.state_source, s.state_at_us, s.started_ms, s.ended_ms, s.end_reason,
                s.location_json, s.updated_ms, \(contextColumn)
            FROM session s LEFT JOIN host h ON h.host_key = s.host_key
            WHERE \(condition)
            ORDER BY s.updated_ms DESC
            """)
        try statement.bind(values)
        var sessions: [StoredSession] = []
        while try statement.step() {
            guard let agent = AgentKind(rawValue: statement.text(0) ?? ""), let id = statement.text(1) else {
                continue
            }
            var session = StoredSession(
                agent: agent, sessionID: id, state: SessionState(rawValue: statement.text(13) ?? "") ?? .unknown,
                updatedMs: statement.int(22))
            session.contextWindow = statement.optionalInt(23)
            session.hostKey = statement.text(2)
            session.hostPID = statement.optionalInt(3).map { Int32(truncatingIfNeeded: $0) }
            session.hostStartMicros = statement.optionalInt(4)
            session.hostCardinality = statement.text(5).flatMap(HostCardinality.init(rawValue:))
            session.hostExitedMs = statement.optionalInt(6)
            session.parentSessionID = statement.text(7)
            session.surface = statement.text(8).flatMap(Surface.init(rawValue:))
            session.origin = statement.text(9)
            session.cwd = statement.text(10)
            session.transcriptPath = statement.text(11)
            session.model = statement.text(12)
            session.nativeState = statement.text(14)
            session.reason = statement.text(15)
            session.stateSource = statement.text(16)
            session.stateAtMicros = statement.int(17)
            session.startedMs = statement.optionalInt(18)
            session.endedMs = statement.optionalInt(19)
            session.endReason = statement.text(20)
            session.location = Self.decodeLocation(statement.text(21))
            sessions.append(session)
        }
        return sessions
    }

    static func decodeLocation(_ text: String?) -> [String: String] {
        guard let text, let data = text.data(using: .utf8),
            let value = try? JSONDecoder().decode([String: String].self, from: data)
        else { return [:] }
        return value
    }

    /// Usage rows in `[fromMs, toMs)`, optionally for one agent's session.
    public func usage(
        fromMs: Int64, toMs: Int64 = .max, agent: AgentKind? = nil, sessionID: String? = nil
    ) throws -> [UsageRecord] {
        var conditions = ["ts_ms >= ?", "ts_ms < ?"]
        var values: [SQLiteValue] = [.int(fromMs), .int(toMs)]
        if let agent {
            conditions.append("agent = ?")
            values.append(.text(agent.rawValue))
        }
        if let sessionID {
            conditions.append("session_id = ?")
            values.append(.text(sessionID))
        }
        let statement = try database.prepare(
            """
            SELECT agent, response_key, session_id, is_sidechain, subagent_id, provider, model, ts_ms, input,
                cache_read, cache_write_short, cache_write_long, output, reasoning, speed, tier, reported_cost_usd
            FROM usage_event WHERE \(conditions.joined(separator: " AND "))
            """)
        try statement.bind(values)
        var records: [UsageRecord] = []
        while try statement.step() {
            guard let agent = AgentKind(rawValue: statement.text(0) ?? "") else { continue }
            records.append(
                UsageRecord(
                    agent: agent, responseKey: statement.text(1) ?? "", sessionID: statement.text(2) ?? "",
                    isSidechain: statement.int(3) != 0, subagentID: statement.text(4), provider: statement.text(5),
                    model: statement.text(6) ?? "unknown", timestampMs: statement.int(7),
                    usage: TokenUsage(
                        input: statement.int(8), cacheRead: statement.int(9), cacheWriteShort: statement.int(10),
                        cacheWriteLong: statement.int(11), output: statement.int(12), reasoning: statement.int(13)),
                    speed: statement.text(14), tier: statement.text(15), reportedCostUSD: statement.optionalDouble(16)))
        }
        return records
    }

    /// The latest snapshot of each rate-limit window.
    public func rateLimits() throws -> [RateLimitSnapshot] {
        let statement = try database.prepare(
            """
            SELECT agent, limit_id, window, observed_ms, used_fraction, window_minutes, resets_at_ms, plan
            FROM rate_limit ORDER BY agent, limit_id, window
            """)
        var limits: [RateLimitSnapshot] = []
        while try statement.step() {
            guard let agent = AgentKind(rawValue: statement.text(0) ?? "") else { continue }
            limits.append(
                RateLimitSnapshot(
                    agent: agent, limitID: statement.text(1) ?? "", window: statement.text(2) ?? "",
                    observedMs: statement.int(3), usedFraction: statement.optionalDouble(4),
                    windowMinutes: statement.optionalInt(5), resetsAtMs: statement.optionalInt(6),
                    plan: statement.text(7)))
        }
        return limits
    }

    public func heartbeats() throws -> [AdapterHeartbeat] {
        let statement = try database.prepare(
            """
            SELECT agent, channel, adapter_version, last_event, last_event_ms, events_total, last_error
            FROM heartbeat ORDER BY agent, channel
            """)
        var beats: [AdapterHeartbeat] = []
        while try statement.step() {
            guard let agent = AgentKind(rawValue: statement.text(0) ?? "") else { continue }
            beats.append(
                AdapterHeartbeat(
                    agent: agent, channel: statement.text(1) ?? "", adapterVersion: statement.text(2),
                    lastEvent: statement.text(3), lastEventMs: statement.optionalInt(4),
                    eventsTotal: statement.int(5), lastError: statement.text(6)))
        }
        return beats
    }

    /// Per-agent counts of known log files and the newest scan, for `doctor`.
    public func logCoverage() throws -> [AgentKind: (files: Int, lastScanMs: Int64)] {
        let statement = try database.prepare(
            "SELECT agent, count(*), max(last_scan_ms) FROM log_file GROUP BY agent")
        var coverage: [AgentKind: (files: Int, lastScanMs: Int64)] = [:]
        while try statement.step() {
            guard let agent = AgentKind(rawValue: statement.text(0) ?? "") else { continue }
            coverage[agent] = (Int(statement.int(1)), statement.int(2))
        }
        return coverage
    }
}
