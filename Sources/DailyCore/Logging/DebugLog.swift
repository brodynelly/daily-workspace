import Foundation

/// One line of the app's own log, as the Debug Log window shows it. The message is already redacted
/// (`DebugLogRedaction`) when the entry is made.
public struct DebugLogEntry: Identifiable, Equatable, Sendable {
    public enum Level: Int, CaseIterable, Comparable, Sendable {
        case debug, info, notice, error, fault

        public var title: String {
            switch self {
            case .debug: return "Debug"
            case .info: return "Info"
            case .notice: return "Notice"
            case .error: return "Error"
            case .fault: return "Fault"
            }
        }

        public static func < (lhs: Level, rhs: Level) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    /// Increases with every entry, so it orders entries and tells new ones from seen ones.
    public let id: Int
    public let date: Date
    public let level: Level
    /// The unified-log category (`luuna`, `vault`, …).
    public let category: String
    public let message: String

    public init(id: Int, date: Date, level: Level, category: String, message: String) {
        self.id = id
        self.date = date
        self.level = level
        self.category = category
        self.message = message
    }

    /// The entry as one line of text, for Copy and the log file.
    public var line: String {
        let time = date.formatted(.iso8601.year().month().day().time(includingFractionalSeconds: true))
        return "\(time) \(level.title.uppercased()) [\(category)] \(message)"
    }
}

/// The last `capacity` log entries in memory (a ring: the oldest entry is dropped for each new one past the
/// capacity). Safe to use from any thread.
public final class DebugLogBuffer: @unchecked Sendable {
    public let capacity: Int
    private let lock = NSLock()
    private var slots: [DebugLogEntry?]
    private var start = 0
    private var count = 0
    private var nextID = 1

    public init(capacity: Int = 5_000) {
        self.capacity = max(1, capacity)
        slots = Array(repeating: nil, count: max(1, capacity))
    }

    /// Adds an entry with `message` redacted, and returns it.
    @discardableResult
    public func append(date: Date, level: DebugLogEntry.Level, category: String, message: String) -> DebugLogEntry {
        lock.lock()
        defer { lock.unlock() }
        let entry = DebugLogEntry(
            id: nextID, date: date, level: level, category: category, message: DebugLogRedaction.redact(message))
        nextID += 1
        slots[(start + count) % capacity] = entry
        if count < capacity {
            count += 1
        } else {
            start = (start + 1) % capacity
        }
        return entry
    }

    /// Every kept entry, oldest first.
    public var entries: [DebugLogEntry] {
        lock.lock()
        defer { lock.unlock() }
        return (0..<count).compactMap { slots[(start + $0) % capacity] }
    }

    /// Forgets every kept entry. Ids keep increasing.
    public func clear() {
        lock.lock()
        defer { lock.unlock() }
        slots = Array(repeating: nil, count: capacity)
        start = 0
        count = 0
    }
}

/// Removes credentials from log text before it is kept or written: bearer tokens, API keys, the values of
/// environment-style assignments (`NAME=value`, `"name": "value"`) whose name says token, key, secret or password,
/// and any long run of key-like characters. Unified-log `<private>` values are already hidden by the system.
public enum DebugLogRedaction {
    public static let mask = "<redacted>"

    private static let patterns: [NSRegularExpression] = [
        #"(?i)\b(bearer|basic)\s+[A-Za-z0-9._~+/=-]{8,}"#,
        #"(?i)\b([A-Z0-9_]*(TOKEN|KEY|SECRET|PASSWORD|PASSWD|AUTH)[A-Z0-9_]*)\s*=\s*("[^"]*"|'[^']*'|\S+)"#,
        #"(?i)("[A-Za-z0-9_-]*(token|key|secret|password|authorization)[A-Za-z0-9_-]*"\s*:\s*)"(?:[^"\\]|\\.)*""#,
        #"\b(sk|pk|rk|ghp|gho|ghu|ghs|github_pat|xox[abpr])[-_][A-Za-z0-9_-]{8,}"#,
        #"\b[A-Za-z0-9_-]{32,}"#,
    ].compactMap { try? NSRegularExpression(pattern: $0) }

    public static func redact(_ text: String) -> String {
        var result = text
        for (index, pattern) in patterns.enumerated() {
            let range = NSRange(result.startIndex..., in: result)
            let template: String
            switch index {
            case 0: template = "$1 " + mask
            case 1: template = "$1=" + mask
            case 2: template = "$1\"" + mask + "\""
            default: template = mask
            }
            result = pattern.stringByReplacingMatches(in: result, range: range, withTemplate: template)
        }
        return result
    }
}

/// The optional on-disk copy of the debug log, `logs/debug.log` in the app folder. Readable only by this user.
/// When it passes `maximumBytes` it becomes `debug.log.1` (replacing the previous one) and a new file starts.
public struct DebugLogFile: Sendable {
    public let url: URL
    public let maximumBytes: Int

    public init(url: URL, maximumBytes: Int = 5 * 1024 * 1024) {
        self.url = url
        self.maximumBytes = maximumBytes
    }

    public static func standard(in directory: WorkspaceDirectory) -> DebugLogFile {
        DebugLogFile(url: directory.url.appendingPathComponent("logs/debug.log"))
    }

    public var rotatedURL: URL { url.appendingPathExtension("1") }

    /// Appends each line, rotating first when the file is already at its size limit.
    public func append(_ lines: [String]) throws {
        guard !lines.isEmpty else { return }
        let manager = FileManager.default
        let folder = url.deletingLastPathComponent()
        if !manager.fileExists(atPath: folder.path) {
            try manager.createDirectory(
                at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
        let size = (try? manager.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
        if size >= maximumBytes {
            if manager.fileExists(atPath: rotatedURL.path) { try manager.removeItem(at: rotatedURL) }
            try manager.moveItem(at: url, to: rotatedURL)
        }
        if !manager.fileExists(atPath: url.path) {
            guard manager.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
                throw CocoaError(.fileWriteUnknown)
            }
        }
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(lines.map { $0 + "\n" }.joined().utf8))
    }
}
