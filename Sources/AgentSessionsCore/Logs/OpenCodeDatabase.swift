import Foundation

/// Reads OpenCode usage from its own SQLite database, read-only, selecting named columns only
/// (message text and titles are never selected). Messages update in place while streaming, so rows
/// are re-read from the last `time_updated` seen and replace earlier copies.
public struct OpenCodeDatabaseReader {
    public static let cursorSource = "opencode:session_message"
    let path: String

    public init(path: String) { self.path = path }

    /// A position in `session_message`: (`time_updated`, `id`). Paging on both columns means any number
    /// of messages sharing one `time_updated` can't stall the reader.
    public struct Cursor: Equatable, Sendable {
        public var time: Int64
        public var id: String

        public init(time: Int64, id: String = "") {
            self.time = time
            self.id = id
        }

        /// Stored as "time:id"; a bare number (older cursors) means "from that time".
        public init(text: String?) {
            let parts = (text ?? "").split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            time = Int64(parts.first ?? "") ?? 0
            id = parts.count > 1 ? String(parts[1]) : ""
        }

        public var text: String { "\(time):\(id)" }

        func isAfter(_ other: Cursor) -> Bool {
            time > other.time || (time == other.time && other.id.utf8.lexicographicallyPrecedes(id.utf8))
        }
    }

    /// Returns the rows changed at or after `cursor` (a `time_updated` value) and the newest time seen.
    public func read(since cursor: Int64, limit: Int = 5000) throws -> (chunk: LogChunk, cursor: Int64) {
        let page = try read(after: Cursor(time: cursor), limit: limit)
        return (page.chunk, page.cursor.time)
    }

    /// Returns up to `limit` rows strictly after `cursor` in (`time_updated`, `id`) order.
    public func read(after cursor: Cursor, limit: Int = 5000) throws -> (chunk: LogChunk, cursor: Cursor) {
        let database = try SQLiteConnection(path: path, readOnly: true)
        database.setBusyTimeout(milliseconds: 200)
        var chunk = LogChunk()
        chunk.replaceRecords = true
        var last = cursor
        let messages = try database.prepare(
            """
            SELECT id, session_id, time_created, time_updated,
                json_extract(data, '$.model.id'), json_extract(data, '$.model.providerID'),
                json_extract(data, '$.tokens.input'), json_extract(data, '$.tokens.output'),
                json_extract(data, '$.tokens.reasoning'), json_extract(data, '$.tokens.cache.read'),
                json_extract(data, '$.tokens.cache.write'), json_extract(data, '$.cost')
            FROM session_message
            WHERE type = 'assistant' AND (time_updated > ? OR (time_updated = ? AND id > ?))
                AND json_type(data, '$.tokens') = 'object'
            ORDER BY time_updated, id LIMIT ?
            """)
        try messages.bind([.int(cursor.time), .int(cursor.time), .text(cursor.id), .int(Int64(limit))])
        var sessions: Set<String> = []
        while try messages.step() {
            guard let id = messages.text(0), let sessionID = messages.text(1) else { continue }
            last = Cursor(time: messages.int(3), id: id)
            sessions.insert(sessionID)
            // OpenCode reports reasoning separately from output; output here includes it.
            let reasoning = messages.int(8)
            let usage = TokenUsage(
                input: messages.int(6), cacheRead: messages.int(9), cacheWriteShort: messages.int(10),
                output: messages.int(7) + reasoning, reasoning: reasoning)
            chunk.records.append(
                UsageRecord(
                    agent: .opencode, responseKey: "msg:" + id, sessionID: sessionID,
                    provider: messages.text(5), model: messages.text(4) ?? "unknown", timestampMs: messages.int(2),
                    usage: usage, reportedCostUSD: messages.optionalDouble(11)))
        }
        chunk.patches = try describe(sessions, in: database)
        return (chunk, last)
    }

    private func describe(_ sessions: Set<String>, in database: SQLiteConnection) throws -> [SessionPatch] {
        let statement = try database.prepare(
            "SELECT directory, parent_id, time_created FROM session_v2 WHERE id = ?")
        return try sessions.sorted().map { sessionID in
            var patch = SessionPatch(agent: .opencode, sessionID: sessionID, stateSource: "log", stateAtMicros: 0)
            try statement.bind([.text(sessionID)])
            if try statement.step() {
                patch.cwd = statement.text(0)
                patch.parentSessionID = statement.text(1)
                patch.startedMs = statement.optionalInt(2)
            }
            return patch
        }
    }
}
