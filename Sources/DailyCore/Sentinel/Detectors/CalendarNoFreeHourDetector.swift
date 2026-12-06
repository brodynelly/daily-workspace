import Foundation

/// `calendar.no-free-hour`: today (from now on) or tomorrow has no free 60 minutes between 09:00 and 18:00. All-day
/// events do not take time. A stricter tuning level divides the hour by the factor, so only a fuller day is flagged.
/// A window shorter than the hour (late in the day) is not checked.
public struct CalendarNoFreeHourDetector: SentinelDetector {
    public let id = "calendar.no-free-hour"
    public let area = SentinelArea.calendar

    public init() {}

    public func detect(_ snapshot: SentinelSnapshot, tuning: SentinelTuning) -> [SentinelCandidate] {
        let needed = 3_600 / tuning.factor(for: id)
        return (0...1).compactMap { offset in check(day: offset, needing: needed, in: snapshot) }
    }

    private func check(day offset: Int, needing needed: TimeInterval, in snapshot: SentinelSnapshot)
        -> SentinelCandidate?
    {
        let day = snapshot.startOfDay(offset: offset)
        guard let opens = snapshot.calendar.date(bySettingHour: 9, minute: 0, second: 0, of: day),
            let closes = snapshot.calendar.date(bySettingHour: 18, minute: 0, second: 0, of: day)
        else { return nil }
        let start = max(opens, snapshot.now)
        guard closes.timeIntervalSince(start) >= needed else { return nil }
        let busy = snapshot.events
            .filter { !$0.isAllDay && $0.start < closes && $0.end > start }
            .sorted { ($0.start, $0.id) < ($1.start, $1.id) }
        guard !busy.isEmpty, Self.longestGap(in: busy, from: start, to: closes) < needed else { return nil }
        let name = offset == 0 ? "today" : "tomorrow"
        let ids = busy.map(\.id)
        return SentinelCandidate(
            detector: id, area: area,
            title: "No free hour between 09:00 and 18:00 \(name) (\(snapshot.dayText(day)))",
            evidence: ids.map { SentinelEvidence(kind: .eventID, id: $0) }, severity: .medium,
            stateKey: ([snapshot.dayText(day)] + ids.sorted()).joined(separator: "|"))
    }

    /// The longest stretch inside `start..<end` that none of `busy` (sorted by start) covers.
    static func longestGap(in busy: [SentinelSnapshot.Event], from start: Date, to end: Date) -> TimeInterval {
        var cursor = start
        var longest: TimeInterval = 0
        for event in busy {
            if event.start > cursor { longest = max(longest, min(event.start, end).timeIntervalSince(cursor)) }
            cursor = max(cursor, event.end)
            if cursor >= end { break }
        }
        return max(longest, end.timeIntervalSince(cursor))
    }
}
