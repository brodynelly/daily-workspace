import Darwin
import Foundation

/// One entry of Claude Code's live session registry (`~/.claude/sessions/<pid>.json`), written by
/// the CLI and by the desktop app's Code tab. Undocumented, so every field is optional and checked;
/// the `<pid>.<hash>.key` files beside them and the messaging socket are never touched.
public struct ClaudeRegistryEntry: Equatable, Sendable {
    public var pid: Int32
    public var sessionID: String
    public var cwd: String?
    public var entrypoint: String?
    public var kind: String?
    public var status: String?
    public var waitingFor: String?
    /// Process start in µs since 1970, from `procStart` (written in UTC without a zone marker).
    public var processStartMicros: Int64?
    public var statusUpdatedMs: Int64?
    public var updatedMs: Int64?
    /// Display only: usually generated from the conversation, so it is never stored.
    public var name: String?

    public var surface: Surface {
        switch entrypoint {
        case "claude-desktop": .claudeDesktop
        case "sdk-cli": .headless
        default: .unknown
        }
    }

    /// The registry's own state: waiting on the user beats busy beats idle.
    public var state: SessionState {
        if waitingFor != nil { return .attention }
        switch status {
        case "busy": return .running
        case "idle": return .idle
        default: return .unknown
        }
    }
}

public enum ClaudeRegistry {
    static let maxFileBytes = 64 * 1024

    public static func read(directory: URL) -> [ClaudeRegistryEntry] {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else { return [] }
        return names.compactMap { name -> ClaudeRegistryEntry? in
            guard isEntryName(name) else { return nil }
            let path = directory.appendingPathComponent(name).path
            guard let identity = FileIdentity.of(path: path), identity.size <= maxFileBytes,
                let data = FileManager.default.contents(atPath: path)
            else { return nil }
            return parse(data, fileName: name)
        }
    }

    /// Only `<digits>.json`.
    static func isEntryName(_ name: String) -> Bool {
        guard name.hasSuffix(".json") else { return false }
        let stem = name.dropLast(5)
        return !stem.isEmpty && stem.count <= 10 && stem.allSatisfy(\.isASCIIDigit)
    }

    public static func parse(_ data: Data, fileName: String) -> ClaudeRegistryEntry? {
        guard let object = JSONValues.object(data), let pid = JSONValues.optionalInt(object["pid"]),
            pid > 1, pid < Int64(Int32.max), fileName == "\(pid).json",
            let sessionID = JSONValues.string(object["sessionId"])
        else { return nil }
        return ClaudeRegistryEntry(
            pid: Int32(pid), sessionID: sessionID, cwd: JSONValues.string(object["cwd"]),
            entrypoint: JSONValues.string(object["entrypoint"]), kind: JSONValues.string(object["kind"]),
            status: JSONValues.string(object["status"]), waitingFor: JSONValues.string(object["waitingFor"]),
            processStartMicros: JSONValues.string(object["procStart"]).flatMap(parseProcessStart),
            statusUpdatedMs: JSONValues.optionalInt(object["statusUpdatedAt"]),
            updatedMs: JSONValues.optionalInt(object["updatedAt"]), name: JSONValues.string(object["name"]))
    }

    /// "Thu Nov 26 08:25:29 2026", a `ctime`-style UTC timestamp, to µs since 1970.
    static func parseProcessStart(_ text: String) -> Int64? {
        let parts = text.split(separator: " ", omittingEmptySubsequences: true)
        let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
        guard parts.count == 5, let month = months.firstIndex(of: String(parts[1])),
            let day = Int(parts[2]), let year = Int(parts[4])
        else { return nil }
        let clock = parts[3].split(separator: ":").compactMap { Int($0) }
        guard clock.count == 3, (1...31).contains(day), clock[0] < 24, clock[1] < 60, clock[2] < 61 else {
            return nil
        }
        let days = Timestamp.daysFromCivil(year: year, month: month + 1, day: day)
        return (days * 86_400 + Int64(clock[0] * 3600 + clock[1] * 60 + clock[2])) * 1_000_000
    }

    /// Finds the live entry for a session, for resolving a hook's host process.
    public static func entry(sessionID: String, in directory: URL) -> ClaudeRegistryEntry? {
        read(directory: directory).first { $0.sessionID == sessionID }
    }
}
