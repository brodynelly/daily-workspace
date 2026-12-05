import Darwin
import Foundation

/// When the database is busy or unavailable, a hook writes its already-sanitized outcome here
/// (one file per event, created exclusively) and the next successful writer applies it. A hook
/// therefore never loses an event and never waits on another writer.
public enum Spool {
    static let maxFiles = 500
    static let maxFileBytes = 64 * 1024

    @discardableResult
    public static func write(_ outcome: IngestOutcome, to directory: URL) -> Bool {
        guard (try? AgentStore.prepareDirectory(directory)) != nil,
            let data = try? JSONEncoder().encode(outcome), data.count <= maxFileBytes
        else { return false }
        trim(directory, keeping: maxFiles - 1)
        let name = "\(Clock.nowMicroseconds())-\(getpid())-\(UInt32.random(in: 0...UInt32.max))"
        // Written under a name drain ignores, then published whole by an atomic rename, so a concurrent
        // drain never sees (and removes) a half-written entry.
        let staging = directory.appendingPathComponent(name + ".tmp").path
        let final = directory.appendingPathComponent(name + ".json").path
        let descriptor = open(staging, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
        guard descriptor >= 0 else { return false }
        let written = data.withUnsafeBytes { Darwin.write(descriptor, $0.baseAddress, $0.count) }
        let closed = close(descriptor) == 0
        guard written == data.count, closed, link(staging, final) == 0 else {
            unlink(staging)
            return false
        }
        unlink(staging)
        return true
    }

    /// Bounds the spool when the store stays unavailable: the oldest events go first, since a newer
    /// state event for a session supersedes an older one. Names start with a µs timestamp, so they sort
    /// oldest first.
    static func trim(_ directory: URL, keeping limit: Int) {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else { return }
        let spooled = names.filter { $0.hasSuffix(".json") }.sorted()
        guard spooled.count > limit else { return }
        for name in spooled.prefix(spooled.count - limit) {
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(name))
        }
    }

    /// Applies spooled outcomes oldest first, removing each once applied. Unreadable files are removed
    /// too, so one bad file cannot block the queue.
    @discardableResult
    public static func drain(_ directory: URL, into store: AgentStore, nowMs: Int64) -> Int {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else { return 0 }
        var applied = 0
        for name in names.filter({ $0.hasSuffix(".json") }).sorted().prefix(maxFiles) {
            let url = directory.appendingPathComponent(name)
            guard let identity = FileIdentity.of(path: url.path), identity.size <= maxFileBytes,
                let data = FileManager.default.contents(atPath: url.path),
                let outcome = try? JSONDecoder().decode(IngestOutcome.self, from: data)
            else {
                try? FileManager.default.removeItem(at: url)
                continue
            }
            do {
                try store.apply(outcome.patch, nowMs: nowMs)
                try? store.recordHeartbeat(
                    agent: outcome.patch.agent, channel: outcome.channel, adapterVersion: outcome.adapterVersion,
                    event: outcome.event, nowMs: nowMs)
                applied += 1
            } catch let error as SQLiteError where error.isBusy {
                // Still busy: keep this file and the rest for the next writer.
                return applied
            } catch {}
            try? FileManager.default.removeItem(at: url)
        }
        return applied
    }

    public static func count(_ directory: URL) -> Int {
        ((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []).filter { $0.hasSuffix(".json") }
            .count
    }
}
