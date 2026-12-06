import Foundation

// MARK: OpenCode database checkpoints

extension AgentStore {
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
}
