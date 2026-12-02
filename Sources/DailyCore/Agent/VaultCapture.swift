import Foundation

/// How the Assistant's quick capture lays out text: one timestamped bullet per item, in a dated captures note in
/// the inbox folder or under a heading of the daily note. Capture asks no questions (no title, folder or tag):
/// the time and the place are filled in for Brody, so getting a thought out of his head costs one line.
public enum VaultCapture {
    /// Where a capture lands.
    public enum Destination: String, CaseIterable, Sendable {
        /// `<inbox folder>/<YYYY-MM-DD> captures.md`, created on first use.
        case inbox
        /// Under the daily note's `Log` heading (added when missing).
        case daily
    }

    /// The inbox folder when Settings → AI → Agent names no auto-apply folder.
    public static let defaultInboxFolder = "00-inbox"
    /// The daily-note heading captures and `/log` lines go under.
    public static let dailyHeading = "Log"
    /// Most items one capture call takes, so a pasted wall of text can't flood a note.
    public static let maxItems = 50

    /// The dated captures note for `day` in `folder`, e.g. `00-inbox/2026-12-02 captures.md`.
    public static func inboxPath(folder: String, day: LocalDay) -> String {
        let trimmed = folder.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        let folder = trimmed.isEmpty ? defaultInboxFolder : trimmed
        return "\(folder)/\(day) captures.md"
    }

    /// The opening of a new captures note.
    public static func inboxHeader(day: LocalDay) -> String {
        "# Captures \(day)\n\n"
    }

    /// `text` as timestamped bullets: one per non-blank line, `- HH:mm item`. A line that already starts with a
    /// list marker or checkbox keeps it (`- [ ] call Sam` stays a checkbox). Nil when there is nothing to capture
    /// or more than `maxItems` lines.
    public static func bullets(_ text: String, time: String) -> String? {
        let items = text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard !items.isEmpty, items.count <= maxItems else { return nil }
        return items.map { item in
            if let rest = checkbox(item) { return "- [ ] \(time) \(rest)" }
            return "- \(time) \(listItem(item))"
        }.joined(separator: "\n") + "\n"
    }

    /// `HH:mm` for `date` in `timeZone`, on a 24-hour clock whatever the locale.
    public static func time(_ date: Date, timeZone: TimeZone) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    }

    /// The text after an open checkbox marker, or nil.
    private static func checkbox(_ item: String) -> String? {
        for marker in ["- [ ] ", "* [ ] ", "+ [ ] "] where item.hasPrefix(marker) {
            return String(item.dropFirst(marker.count))
        }
        return nil
    }

    /// The item without a leading bullet marker.
    private static func listItem(_ item: String) -> String {
        for marker in ["- ", "* ", "+ ", "• "] where item.hasPrefix(marker) {
            return String(item.dropFirst(marker.count))
        }
        return item
    }
}

/// A stable pseudo-random order: the same seed gives the same order on every Mac and every launch (Swift's own
/// hashing is randomized per process), so a day's resurfaced notes don't reshuffle on each question.
public struct StableShuffle: Sendable {
    private var state: UInt64

    /// Seeded by FNV-1a of `seed`'s UTF-8 bytes.
    public init(seed: String) {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in seed.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100_0000_01b3
        }
        state = hash
    }

    /// The next SplitMix64 value.
    public mutating func next() -> UInt64 {
        state = state &+ 0x9e37_79b9_7f4a_7c15
        var value = state
        value = (value ^ (value >> 30)) &* 0xbf58_476d_1ce4_e5b9
        value = (value ^ (value >> 27)) &* 0x94d0_49bb_1331_11eb
        return value ^ (value >> 31)
    }

    /// `items` in this generator's order (Fisher–Yates).
    public mutating func shuffled<T>(_ items: [T]) -> [T] {
        var result = items
        guard result.count > 1 else { return result }
        for index in stride(from: result.count - 1, to: 0, by: -1) {
            let other = Int(next() % UInt64(index + 1))
            result.swapAt(index, other)
        }
        return result
    }
}
