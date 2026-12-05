import Foundation

extension WorkspaceDirectory {
    /// When snoozed Mail and Gmail messages come back (`MailSnoozes`). App-written; holds message ids, never text.
    public var mailSnoozesURL: URL { url.appendingPathComponent("mail-snoozes.json") }
}

/// Messages hidden from the Mail screen until a time. Only the app's own view changes: nothing is written to Mail
/// or Gmail, and the message keeps its native status there. Keys are open-loop ids (`gmail:<id>`, `mail:<id>`).
public struct MailSnoozes: Codable, Equatable, Sendable {
    public var until: [String: Date]

    public init(until: [String: Date] = [:]) {
        self.until = until
    }

    /// Whether `id` is hidden at `now`.
    public func hides(_ id: String, now: Date) -> Bool {
        until[id].map { $0 > now } ?? false
    }

    /// Only snoozes that have not come back yet.
    public func pruned(now: Date) -> MailSnoozes {
        MailSnoozes(until: until.filter { $0.value > now })
    }

    /// When "later today", "tomorrow" and "next week" wake, from `now` in `calendar`: 3 hours on, 8 AM tomorrow and
    /// 8 AM next Monday.
    public static func wakeTimes(now: Date, calendar: Calendar) -> [Date] {
        let laterToday = now.addingTimeInterval(3 * 60 * 60)
        // Set as a clock time on tomorrow's date, so a daylight-saving change still wakes at 8 AM.
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))
            .flatMap { calendar.date(bySettingHour: 8, minute: 0, second: 0, of: $0) }
        // Searched from the end of today, so early on a Monday it is the following Monday, not this morning.
        let endOfToday = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))
        let monday = endOfToday.flatMap {
            calendar.nextDate(
                after: $0, matching: DateComponents(hour: 8, minute: 0, weekday: 2), matchingPolicy: .nextTime)
        }
        return [laterToday] + [tomorrow, monday].compactMap { $0 }
    }
}

/// Reads and writes `mail-snoozes.json`. An unreadable file is moved aside, never overwritten.
public struct MailSnoozeFile: Sendable {
    public let url: URL

    public init(directory: WorkspaceDirectory) {
        url = directory.mailSnoozesURL
    }

    public func load() throws -> MailSnoozes {
        guard FileManager.default.fileExists(atPath: url.path) else { return MailSnoozes() }
        let data = try Data(contentsOf: url)
        do {
            return try Self.decoder.decode(MailSnoozes.self, from: data)
        } catch {
            try PrivateFile.moveAside(url)
            return MailSnoozes()
        }
    }

    public func save(_ snoozes: MailSnoozes) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        try PrivateFile.write(try encoder.encode(snoozes), to: url)
    }

    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
