import Darwin
import Foundation
import notify

/// What `agentctl` remembers about one agent log file, so each scan reads only new bytes.
public struct LogFileState: Equatable, Sendable {
    public var id: Int64?
    public var agent: AgentKind
    public var format: String
    public var path: String
    public var identity: FileIdentity
    public var offset: Int64
    public var headHash: String
    public var parserVersion: Int
    /// Parser state that must survive between chunks (for example Codex's turn-to-model map).
    public var context: String?
    public var lastScanMs: Int64

    public init(
        id: Int64? = nil, agent: AgentKind, format: String, path: String, identity: FileIdentity, offset: Int64,
        headHash: String, parserVersion: Int, context: String? = nil, lastScanMs: Int64
    ) {
        self.id = id
        self.agent = agent
        self.format = format
        self.path = path
        self.identity = identity
        self.offset = offset
        self.headHash = headHash
        self.parserVersion = parserVersion
        self.context = context
        self.lastScanMs = lastScanMs
    }
}

/// Everything one scanned chunk produced, committed in one transaction with the new offset.
public struct LogChunk: Sendable {
    public var records: [UsageRecord] = []
    public var patches: [SessionPatch] = []
    public var rateLimits: [RateLimitSnapshot] = []
    /// OpenCode messages change in place, so its rows replace instead of being ignored.
    public var replaceRecords = false

    public init() {}
}

/// The single writer. Each `agentctl` process opens its own connection; SQLite's WAL and
/// `BEGIN IMMEDIATE` serialize the writers, and every transaction stays short.
public final class AgentStore {
    public static let schemaVersion = AgentStoreSchema.version
    public let paths: AgentPaths
    let database: SQLiteConnection

    public init(paths: AgentPaths, busyTimeoutMilliseconds: Int32 = 250) throws {
        self.paths = paths
        try Self.prepareDirectory(paths.stateDirectory)
        let existed = FileManager.default.fileExists(atPath: paths.database.path)
        database = try SQLiteConnection(path: paths.database.path, readOnly: false)
        database.setBusyTimeout(milliseconds: busyTimeoutMilliseconds)
        database.persistWAL()
        try database.execute("PRAGMA journal_mode=WAL")
        try database.execute("PRAGMA synchronous=NORMAL")
        try AgentStoreSchema.migrate(database)
        if !existed { chmod(paths.database.path, 0o600) }
    }

    static func prepareDirectory(_ directory: URL) throws {
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }

    /// Tells readers to refresh. Cheap; posted once per command, not per row.
    public static func postChange() { notify_post(AgentSessionsSignal.name) }

    // MARK: Sessions

    public func apply(_ patch: SessionPatch, nowMs: Int64) throws {
        try database.transaction { try applyInTransaction(patch, nowMs: nowMs) }
    }

    func applyInTransaction(_ patch: SessionPatch, nowMs: Int64) throws {
        try updateDetails(patch, nowMs: nowMs)
        try updateState(patch, nowMs: nowMs)
    }

    private func updateDetails(_ patch: SessionPatch, nowMs: Int64) throws {
        let key: [SQLiteValue] = [.text(patch.agent.rawValue), .text(patch.sessionID)]
        // `updated_ms` is the session's last activity: event time for hooks and adapters, the newest
        // logged response for logs (set in `commit`), never the time a scan happened to run.
        let fromLog = patch.stateSource == "log"
        let activity: Int64? = fromLog ? nil : nowMs
        try database.prepare(
            "INSERT INTO session(agent, session_id, updated_ms) VALUES (?, ?, ?) ON CONFLICT DO NOTHING"
        ).run(key + [.int(activity ?? patch.startedMs ?? 0)])
        if let host = patch.host { try upsertHost(host, agent: patch.agent, nowMs: nowMs) }
        let location = try patch.location.flatMap { String(bytes: try JSONEncoder().encode($0), encoding: .utf8) }
        try database.prepare(
            """
            UPDATE session SET host_key = COALESCE(?, host_key), parent_session_id = COALESCE(?, parent_session_id),
                surface = COALESCE(?, surface), origin = COALESCE(?, origin), cwd = COALESCE(?, cwd),
                transcript_path = COALESCE(?, transcript_path), model = COALESCE(?, model),
                context_window = COALESCE(?, context_window),
                location_json = COALESCE(?, location_json), started_ms = COALESCE(started_ms, ?),
                updated_ms = MAX(updated_ms, COALESCE(?, updated_ms))
            WHERE agent = ? AND session_id = ?
            """
        ).run(
            [
                .optional(patch.host?.key), .optional(patch.parentSessionID), .optional(patch.surface?.rawValue),
                .optional(patch.origin), .optional(patch.cwd), .optional(patch.transcriptPath),
                .optional(patch.model), .optional(patch.contextWindow), .optional(location),
                .optional(patch.startedMs), .optional(activity),
            ] + key)
    }

    private func upsertHost(_ host: HostIdentity, agent: AgentKind, nowMs: Int64) throws {
        try database.prepare(
            """
            INSERT INTO host(host_key, pid, start_us, agent, cardinality, exe, first_seen_ms, last_seen_ms)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(host_key) DO UPDATE SET last_seen_ms = excluded.last_seen_ms,
                cardinality = excluded.cardinality, exe = COALESCE(excluded.exe, exe)
            """
        ).run(
            [
                .text(host.key), .int(Int64(host.pid)), .int(host.startMicros), .text(agent.rawValue),
                .text(host.cardinality.rawValue), .optional(host.executable), .int(nowMs), .int(nowMs),
            ])
    }

    // MARK: Usage and logs

    /// Inserts usage rows. Returns how many were new (or replaced, for `replace`).
    @discardableResult
    public func insertUsage(_ records: [UsageRecord], replace: Bool = false, logFileID: Int64? = nil) throws -> Int {
        try database.transaction { try insertUsageInTransaction(records, replace: replace, logFileID: logFileID) }
    }

    private static let usageColumns = [
        "session_id", "is_sidechain", "subagent_id", "provider", "model", "ts_ms", "input", "cache_read",
        "cache_write_short", "cache_write_long", "output", "reasoning", "speed", "tier", "reported_cost_usd",
        "log_file_id",
    ]
    private static let insertUsageSQL = """
        INSERT INTO usage_event(agent, response_key, \(usageColumns.joined(separator: ", ")))
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(agent, response_key)
        """
    // OpenCode rereads the last timestamp. An identical row needs no write or increment to the scan count.
    private static let replaceUsageSQL: String = {
        let update = usageColumns.map { "\($0) = excluded.\($0)" }.joined(separator: ", ")
        let changed = usageColumns.map { "usage_event.\($0) IS NOT excluded.\($0)" }.joined(separator: " OR ")
        return insertUsageSQL + " DO UPDATE SET \(update) WHERE \(changed)"
    }()

    func insertUsageInTransaction(_ records: [UsageRecord], replace: Bool, logFileID: Int64?) throws -> Int {
        guard !records.isEmpty else { return 0 }
        let statement = try database.prepare(replace ? Self.replaceUsageSQL : Self.insertUsageSQL + " DO NOTHING")
        var inserted = 0
        for record in records {
            let usage = record.usage
            try statement.run(
                [
                    .text(record.agent.rawValue), .text(record.responseKey), .text(record.sessionID),
                    .int(record.isSidechain ? 1 : 0), .optional(record.subagentID), .optional(record.provider),
                    .text(record.model), .int(record.timestampMs), .int(usage.input), .int(usage.cacheRead),
                    .int(usage.cacheWriteShort), .int(usage.cacheWriteLong), .int(usage.output),
                    .int(usage.reasoning), .optional(record.speed), .optional(record.tier),
                    .optional(record.reportedCostUSD), .optional(logFileID),
                ])
            inserted += database.changes
        }
        return inserted
    }

    public func logFile(path: String) throws -> LogFileState? {
        try logFiles(where: "path = ?", [.text(path)]).first
    }

    /// Every known log file, keyed by path, loaded in one query so a full scan can skip unchanged files.
    public func allLogFiles() throws -> [String: LogFileState] {
        Dictionary(try logFiles(where: "1", []).map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
    }

    private func logFiles(where condition: String, _ values: [SQLiteValue]) throws -> [LogFileState] {
        let statement = try database.prepare(
            """
            SELECT id, agent, format, path, dev, ino, size, mtime_ns, offset, head_hash, parser_version, ctx_json,
                last_scan_ms FROM log_file WHERE \(condition)
            """)
        try statement.bind(values)
        var files: [LogFileState] = []
        while try statement.step() {
            guard let agent = AgentKind(rawValue: statement.text(1) ?? ""), let path = statement.text(3) else {
                continue
            }
            files.append(
                LogFileState(
                    id: statement.int(0), agent: agent, format: statement.text(2) ?? "", path: path,
                    identity: FileIdentity(
                        device: statement.int(4), inode: statement.int(5), size: statement.int(6),
                        modifiedNanoseconds: statement.int(7)),
                    offset: statement.int(8), headHash: statement.text(9) ?? "",
                    parserVersion: Int(statement.int(10)), context: statement.text(11),
                    lastScanMs: statement.int(12)))
        }
        return files
    }

    /// Commits a chunk and its new offset atomically and returns how many usage rows were new. Returns nil,
    /// writing nothing, when another process moved the stored offset since `expectedOffset` was read
    /// (it already counted these bytes).
    @discardableResult
    public func commit(_ chunk: LogChunk, file: LogFileState, expectedOffset: Int64?, nowMs: Int64) throws -> Int? {
        try database.transaction {
            let current = try database.scalarInt("SELECT offset FROM log_file WHERE path = ?", [.text(file.path)])
            guard current == expectedOffset else { return nil }
            let fileID = try upsertLogFile(file, nowMs: nowMs)
            for patch in chunk.patches { try applyInTransaction(patch, nowMs: nowMs) }
            let inserted = try insertUsageInTransaction(chunk.records, replace: chunk.replaceRecords, logFileID: fileID)
            for limit in chunk.rateLimits { try upsertRateLimitInTransaction(limit) }
            try touchSessions(for: chunk.records)
            return inserted
        }
    }

    /// Moves each session's last activity up to its newest logged response.
    private func touchSessions(for records: [UsageRecord]) throws {
        var newest: [String: UsageRecord] = [:]
        for record in records {
            let key = "\(record.agent.rawValue):\(record.sessionID)"
            if record.timestampMs > (newest[key]?.timestampMs ?? .min) { newest[key] = record }
        }
        let statement = try database.prepare(
            "UPDATE session SET updated_ms = MAX(updated_ms, ?) WHERE agent = ? AND session_id = ?")
        for record in newest.values {
            try statement.run([.int(record.timestampMs), .text(record.agent.rawValue), .text(record.sessionID)])
        }
    }

    private func upsertLogFile(_ file: LogFileState, nowMs: Int64) throws -> Int64 {
        let identity = file.identity
        try database.prepare(
            """
            INSERT INTO log_file(agent, format, path, dev, ino, size, mtime_ns, offset, head_hash, parser_version,
                ctx_json, last_scan_ms) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(path) DO UPDATE SET agent = excluded.agent, format = excluded.format, dev = excluded.dev,
                ino = excluded.ino, size = excluded.size, mtime_ns = excluded.mtime_ns, offset = excluded.offset,
                head_hash = excluded.head_hash, parser_version = excluded.parser_version,
                ctx_json = excluded.ctx_json, last_scan_ms = excluded.last_scan_ms
            """
        ).run(
            [
                .text(file.agent.rawValue), .text(file.format), .text(file.path), .int(identity.device),
                .int(identity.inode), .int(identity.size), .int(identity.modifiedNanoseconds), .int(file.offset),
                .text(file.headHash), .int(Int64(file.parserVersion)), .optional(file.context), .int(nowMs),
            ])
        return try database.scalarInt("SELECT id FROM log_file WHERE path = ?", [.text(file.path)]) ?? 0
    }

    // MARK: Rate limits, cursors, heartbeats

    public func upsertRateLimit(_ limit: RateLimitSnapshot) throws {
        try database.transaction { try upsertRateLimitInTransaction(limit) }
    }

    private func upsertRateLimitInTransaction(_ limit: RateLimitSnapshot) throws {
        try database.prepare(
            """
            INSERT INTO rate_limit(agent, limit_id, window, observed_ms, used_fraction, window_minutes,
                resets_at_ms, plan) VALUES (?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(agent, limit_id, window) DO UPDATE SET observed_ms = excluded.observed_ms,
                used_fraction = excluded.used_fraction, window_minutes = excluded.window_minutes,
                resets_at_ms = excluded.resets_at_ms, plan = excluded.plan
            WHERE excluded.observed_ms >= rate_limit.observed_ms
            """
        ).run(
            [
                .text(limit.agent.rawValue), .text(limit.limitID), .text(limit.window), .int(limit.observedMs),
                .optional(limit.usedFraction), .optional(limit.windowMinutes), .optional(limit.resetsAtMs),
                .optional(limit.plan),
            ])
    }

    public func cursor(_ source: String) throws -> String? {
        let statement = try database.prepare("SELECT cursor FROM db_cursor WHERE source = ?")
        try statement.bind([.text(source)])
        return try statement.step() ? statement.text(0) : nil
    }

    struct OpenCodeCheckpoint: Equatable {
        let position: String?
        let revision: String?
    }

    private static let openCodeRevisionKey = OpenCodeDatabaseReader.cursorSource + ":revision"

    /// Read the position and revision from one SQLite snapshot. Older stores have only the position.
    func openCodeCheckpoint() throws -> OpenCodeCheckpoint {
        let statement = try database.prepare(
            "SELECT cursor, (SELECT cursor FROM db_cursor WHERE source = ?) FROM db_cursor WHERE source = ?")
        try statement.bind([.text(Self.openCodeRevisionKey), .text(OpenCodeDatabaseReader.cursorSource)])
        guard try statement.step() else { return OpenCodeCheckpoint(position: nil, revision: nil) }
        return OpenCodeCheckpoint(position: statement.text(0), revision: statement.text(1))
    }

    /// Commit rows and advance the scan revision even when replay leaves the durable high-water mark in place.
    /// A concurrent reader with an old snapshot then cannot overwrite newer data at the same timestamp.
    @discardableResult
    func commitOpenCodePage(
        _ chunk: LogChunk, endingAt next: OpenCodeDatabaseReader.Cursor, expected checkpoint: OpenCodeCheckpoint,
        nowMs: Int64
    ) throws -> (inserted: Int, checkpoint: OpenCodeCheckpoint)? {
        try database.transaction {
            guard try openCodeCheckpoint() == checkpoint else { return nil }
            for patch in chunk.patches { try applyInTransaction(patch, nowMs: nowMs) }
            let written = try insertUsageInTransaction(chunk.records, replace: chunk.replaceRecords, logFileID: nil)
            for limit in chunk.rateLimits { try upsertRateLimitInTransaction(limit) }
            try touchSessions(for: chunk.records)
            let update = try database.prepare("INSERT OR REPLACE INTO db_cursor(source, cursor) VALUES (?, ?)")
            let revision = UUID().uuidString
            try update.run([.text(Self.openCodeRevisionKey), .text(revision)])
            let prior = OpenCodeDatabaseReader.Cursor(text: checkpoint.position)
            let position: String
            if let previous = checkpoint.position, !next.isAfter(prior) {
                position = previous
            } else {
                position = next.text
                try update.run([.text(OpenCodeDatabaseReader.cursorSource), .text(position)])
            }
            return (written, OpenCodeCheckpoint(position: position, revision: revision))
        }
    }

    /// Records that an adapter or hook reported, so `doctor` can tell "reporting" from "silent".
    public func recordHeartbeat(
        agent: AgentKind, channel: String, adapterVersion: String?, event: String?, nowMs: Int64,
        error: String? = nil
    ) throws {
        try database.prepare(
            """
            INSERT INTO heartbeat(agent, channel, adapter_version, last_event, last_event_ms, events_total, last_error)
            VALUES (?, ?, ?, ?, ?, 1, ?)
            ON CONFLICT(agent, channel) DO UPDATE SET adapter_version = COALESCE(excluded.adapter_version,
                adapter_version), last_event = excluded.last_event, last_event_ms = excluded.last_event_ms,
                events_total = events_total + 1, last_error = excluded.last_error
            """
        ).run(
            [
                .text(agent.rawValue), .text(channel), .optional(adapterVersion), .optional(event), .int(nowMs),
                .optional(error),
            ])
    }

    public func markHostExited(_ hostKey: String, nowMs: Int64) throws {
        try database.prepare("UPDATE host SET exited_ms = COALESCE(exited_ms, ?) WHERE host_key = ?")
            .run([.int(nowMs), .text(hostKey)])
    }
}

// MARK: Session state

extension AgentStore {
    /// Applies a hook or adapter outcome and counts it in its channel's heartbeat. A `PostToolUse`
    /// (`resolvesAttentionOnly`) changes only its own session, and only while that session is in `attention`;
    /// otherwise it writes nothing and returns false.
    @discardableResult
    public func apply(_ outcome: IngestOutcome, nowMs: Int64) throws -> Bool {
        if outcome.resolvesAttentionOnly == true {
            guard try resolveAttention(outcome.patch, nowMs: nowMs) else { return false }
        } else {
            try apply(outcome.patch, nowMs: nowMs)
        }
        try? recordHeartbeat(
            agent: outcome.patch.agent, channel: outcome.channel, adapterVersion: outcome.adapterVersion,
            event: outcome.event, nowMs: nowMs)
        return true
    }

    /// Applies `patch` only if its session is still in `attention`. The condition is part of the state UPDATE
    /// itself, so no other writer can change the session between a check and the write.
    func resolveAttention(_ patch: SessionPatch, nowMs: Int64) throws -> Bool {
        try database.transaction {
            guard try updateState(patch, nowMs: nowMs, onlyFrom: .attention) else { return false }
            try updateDetails(patch, nowMs: nowMs)
            return true
        }
    }

    /// Returns whether the session's state changed. `onlyFrom` limits the change to a session in that state
    /// (`state` is NOT NULL, so a nil `onlyFrom` matches every row).
    @discardableResult
    private func updateState(_ patch: SessionPatch, nowMs: Int64, onlyFrom required: SessionState? = nil) throws
        -> Bool
    {
        guard let state = patch.state else { return false }
        let key: [SQLiteValue] = [.text(patch.agent.rawValue), .text(patch.sessionID)]
        let ended = state == .ended
        try database.prepare(
            """
            UPDATE session SET state = ?, native_state = ?, reason = ?, state_source = ?, state_at_us = ?,
                ended_ms = CASE WHEN ? THEN COALESCE(ended_ms, ?) ELSE NULL END,
                end_reason = CASE WHEN ? THEN ? ELSE NULL END
            WHERE agent = ? AND session_id = ? AND state_at_us <= ? AND state = COALESCE(?, state)
            """
        ).run(
            [
                .text(state.rawValue), .optional(patch.nativeState), .optional(patch.reason),
                .text(patch.stateSource), .int(patch.stateAtMicros), .int(ended ? 1 : 0), .int(nowMs),
                .int(ended ? 1 : 0), .optional(patch.endReason),
            ] + key + [.int(patch.stateAtMicros), .optional(required?.rawValue)])
        return database.changes > 0
    }
}
