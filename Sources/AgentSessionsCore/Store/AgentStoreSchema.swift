import Foundation

public enum AgentStoreSchemaError: Error, Equatable, Sendable {
    /// The database was written by a newer `agentctl`. Never downgrade or drop it.
    case newerSchema(found: Int, supported: Int)
    /// The database's minimum reader is above what this reader understands.
    case unsupportedReader(minimum: Int, reader: Int)
}

/// Schema versions. Migrations only ever add to or alter tables in place: `usage_event` is the lasting
/// record (agents delete or archive their own logs), so it is never dropped and rebuilt.
enum AgentStoreSchema {
    static let version = 2
    /// Readers at or above this version can read a database at `version`. Version 2 only adds a
    /// column, so version-1 readers still read it.
    static let minimumReader = 1

    static let migrations: [Int: [String]] = [
        1: [
            """
            CREATE TABLE meta(key TEXT PRIMARY KEY, value TEXT NOT NULL) STRICT
            """,
            """
            CREATE TABLE host(
                host_key TEXT PRIMARY KEY, pid INTEGER NOT NULL, start_us INTEGER NOT NULL,
                agent TEXT NOT NULL, cardinality TEXT NOT NULL, exe TEXT,
                first_seen_ms INTEGER NOT NULL, last_seen_ms INTEGER NOT NULL, exited_ms INTEGER) STRICT
            """,
            """
            CREATE TABLE session(
                agent TEXT NOT NULL, session_id TEXT NOT NULL, host_key TEXT, parent_session_id TEXT,
                surface TEXT, origin TEXT, cwd TEXT, transcript_path TEXT, model TEXT,
                state TEXT NOT NULL DEFAULT 'unknown', native_state TEXT, reason TEXT, state_source TEXT,
                state_at_us INTEGER NOT NULL DEFAULT 0, started_ms INTEGER, ended_ms INTEGER, end_reason TEXT,
                location_json TEXT, updated_ms INTEGER NOT NULL,
                PRIMARY KEY(agent, session_id)) STRICT
            """,
            "CREATE INDEX session_state ON session(state, updated_ms)",
            "CREATE INDEX session_host ON session(host_key)",
            """
            CREATE TABLE usage_event(
                agent TEXT NOT NULL, response_key TEXT NOT NULL, session_id TEXT NOT NULL,
                is_sidechain INTEGER NOT NULL DEFAULT 0, subagent_id TEXT, provider TEXT, model TEXT NOT NULL,
                ts_ms INTEGER NOT NULL, input INTEGER NOT NULL, cache_read INTEGER NOT NULL,
                cache_write_short INTEGER NOT NULL, cache_write_long INTEGER NOT NULL,
                output INTEGER NOT NULL, reasoning INTEGER NOT NULL, speed TEXT, tier TEXT,
                reported_cost_usd REAL, log_file_id INTEGER,
                PRIMARY KEY(agent, response_key)) STRICT, WITHOUT ROWID
            """,
            "CREATE INDEX usage_ts ON usage_event(ts_ms)",
            "CREATE INDEX usage_session ON usage_event(agent, session_id)",
            """
            CREATE TABLE log_file(
                id INTEGER PRIMARY KEY, agent TEXT NOT NULL, format TEXT NOT NULL, path TEXT NOT NULL UNIQUE,
                dev INTEGER NOT NULL, ino INTEGER NOT NULL, size INTEGER NOT NULL, mtime_ns INTEGER NOT NULL,
                offset INTEGER NOT NULL, head_hash TEXT NOT NULL, parser_version INTEGER NOT NULL,
                ctx_json TEXT, last_scan_ms INTEGER NOT NULL) STRICT
            """,
            "CREATE TABLE db_cursor(source TEXT PRIMARY KEY, cursor TEXT NOT NULL) STRICT",
            """
            CREATE TABLE rate_limit(
                agent TEXT NOT NULL, limit_id TEXT NOT NULL, window TEXT NOT NULL, observed_ms INTEGER NOT NULL,
                used_fraction REAL, window_minutes INTEGER, resets_at_ms INTEGER, plan TEXT,
                PRIMARY KEY(agent, limit_id, window)) STRICT
            """,
            """
            CREATE TABLE heartbeat(
                agent TEXT NOT NULL, channel TEXT NOT NULL, adapter_version TEXT, last_event TEXT,
                last_event_ms INTEGER, events_total INTEGER NOT NULL DEFAULT 0, last_error TEXT,
                PRIMARY KEY(agent, channel)) STRICT
            """,
        ],
        // The model's context window as the agent reports it (Codex `model_context_window`).
        2: ["ALTER TABLE session ADD COLUMN context_window INTEGER"],
    ]

    static func migrate(_ database: SQLiteConnection) throws {
        let current = database.userVersion
        guard current <= version else { throw AgentStoreSchemaError.newerSchema(found: current, supported: version) }
        guard current < version else { return }
        for next in (current + 1)...version {
            try database.transaction {
                // Another process may have migrated while this one waited for the write lock.
                guard database.userVersion < next else { return }
                for statement in migrations[next] ?? [] { try database.execute(statement) }
                let meta = try database.prepare("INSERT OR REPLACE INTO meta(key, value) VALUES (?, ?)")
                try meta.run([.text("schema_version"), .text(String(next))])
                try meta.run([.text("min_reader"), .text(String(minimumReader))])
                try database.execute("PRAGMA user_version = \(next)")
            }
        }
    }

    /// Checks a database before reading it. A newer schema is readable while its `min_reader` allows.
    static func checkReadable(_ database: SQLiteConnection, readerVersion: Int = version) throws {
        let found = database.userVersion
        guard found > 0 else { return }
        if found > readerVersion {
            let statement = try database.prepare("SELECT value FROM meta WHERE key = 'min_reader'")
            let minimum = try statement.step() ? Int(statement.text(0) ?? "") ?? found : found
            guard minimum <= readerVersion else {
                throw AgentStoreSchemaError.unsupportedReader(minimum: minimum, reader: readerVersion)
            }
        }
    }
}
