import Foundation

// Small helpers the detectors share: day boundaries in the snapshot's calendar and the wording of ages and times.
// Every value a title uses comes from the snapshot (adapters), never from a model.

extension SentinelSnapshot {
    /// Midnight at the start of `now`'s day.
    var startOfToday: Date { calendar.startOfDay(for: now) }

    /// Midnight `days` days after today's (negative for earlier days).
    func startOfDay(offset days: Int) -> Date {
        calendar.date(byAdding: .day, value: days, to: startOfToday) ?? startOfToday
    }

    /// Today's midnight plus `hours`, which may be fractional or past 24 after tuning.
    func today(atHour hours: Double) -> Date { startOfToday.addingTimeInterval(hours * 3_600) }

    func days(since date: Date) -> Double { now.timeIntervalSince(date) / 86_400 }

    func hours(since date: Date) -> Double { now.timeIntervalSince(date) / 3_600 }

    /// Whole calendar days from `date`'s day to today (0 for today, 1 for yesterday).
    func calendarDays(since date: Date) -> Int {
        calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: startOfToday).day ?? 0
    }

    /// `2026-12-06`.
    func dayText(_ date: Date) -> String { LocalDay(date, calendar: calendar).description }

    /// `09:30`, on the 24-hour clock.
    func clockText(_ date: Date) -> String {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    }
}

enum SentinelWording {
    /// A state key part for a moment: whole seconds since 1970.
    static func stamp(_ date: Date) -> String { String(Int(date.timeIntervalSince1970.rounded(.down))) }

    /// `1 day` or `9 days`.
    static func days(_ value: Double) -> String {
        let whole = max(Int(value.rounded(.down)), 0)
        return whole == 1 ? "1 day" : "\(whole) days"
    }

    /// `1 hour` or `3 hours`.
    static func hours(_ value: Double) -> String {
        let whole = max(Int(value.rounded(.down)), 0)
        return whole == 1 ? "1 hour" : "\(whole) hours"
    }

    /// `text` on one line, cut to `limit` characters with an ellipsis.
    static func snippet(_ text: String, limit: Int = 70) -> String {
        let line = text.components(separatedBy: .newlines).joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
        guard line.count > limit else { return line }
        return String(line.prefix(limit)).trimmingCharacters(in: .whitespaces) + "…"
    }
}
