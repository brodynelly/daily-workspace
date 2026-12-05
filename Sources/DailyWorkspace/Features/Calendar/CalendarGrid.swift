import SwiftUI

/// The grid's measures and the pure arithmetic behind them, so they can be tested without a view.
enum CalendarGrid {
    static let hourHeight: CGFloat = 48
    static let dayHeight = hourHeight * 24
    /// The time axis: wide enough for "12:45 PM" in the caption size.
    static let timeWidth: CGFloat = 64
    /// Room above midnight so its label clears the all-day row.
    static let topInset: CGFloat = 10
    /// Half a caption line: hour labels sit centred on their line.
    static let labelCenter: CGFloat = 7
    /// The hour at the top of the grid when it appears: the working day from 8 AM is in view, with an hour of
    /// context above it.
    static let openingHour = 7
    /// How close to the opening hour the current time may be and still sit clear of the top edge.
    static let openingClearance = 15

    /// Where the grid opens, from the current minute (nil while the shown week does not hold today) and how many
    /// hours the viewport shows: the opening hour at the top; the hour before now at the top when now is earlier
    /// than that (or too close to the top edge to read); now's hour centred when now is below the visible hours.
    static func openingTarget(nowMinute: Int?, visibleHours: Double) -> (hour: Int, anchor: UnitPoint) {
        guard let nowMinute else { return (openingHour, .top) }
        let nowHour = nowMinute / 60
        if nowMinute < openingHour * 60 + openingClearance { return (max(0, nowHour - 1), .top) }
        if Double(nowMinute) / 60 > Double(openingHour) + visibleHours - 1 { return (nowHour, .center) }
        return (openingHour, .top)
    }
    /// The shortest event block, so a 5-minute event still has room for its title.
    static let minimumBlock: CGFloat = 20

    /// The seven days of `week`.
    static func days(of week: DateInterval, calendar: Calendar = .current) -> [Date] {
        (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: week.start) }
    }

    /// Whether one of `week`'s days is the day of `date`.
    static func week(_ week: DateInterval, holds date: Date, calendar: Calendar = .current) -> Bool {
        days(of: week, calendar: calendar).contains { calendar.isDate($0, inSameDayAs: date) }
    }

    /// Minutes since midnight.
    static func minute(of date: Date, calendar: Calendar = .current) -> Int {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }

    /// The grid's vertical position for a minute of the day.
    static func y(minute: Int) -> CGFloat { CGFloat(minute) / 60 * hourHeight }

    /// An event block's height for its length, never shorter than `minimumBlock`.
    static func blockHeight(minutes: Int) -> CGFloat {
        max(minimumBlock, CGFloat(minutes) / 60 * hourHeight - Metrics.borderWidth * 2)
    }

    /// How many lines of title fit a block of `height`; a block of two lines or more also shows its start time.
    static func titleLines(height: CGFloat) -> Int { max(1, Int((height - Space.s1) / 14)) }

    /// An hour's label shows unless the current time's label sits on top of it.
    static func showsLabel(hour: Int, nowMinute: Int?) -> Bool {
        guard let nowMinute else { return true }
        return abs(hour * 60 - nowMinute) >= 15
    }

    static func overlaps(_ event: AgendaEvent, day: Date, calendar: Calendar = .current) -> Bool {
        guard let end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: day)) else { return false }
        return event.start < end && event.end > calendar.startOfDay(for: day)
    }

    static func allDay(_ events: [AgendaEvent], on day: Date, calendar: Calendar = .current) -> [AgendaEvent] {
        events.filter { $0.isAllDay && overlaps($0, day: day, calendar: calendar) }
    }

    static func timed(_ events: [AgendaEvent], on day: Date, calendar: Calendar = .current) -> [AgendaEvent] {
        events.filter { !$0.isAllDay && overlaps($0, day: day, calendar: calendar) }
    }
}

/// A connected overlap group shares its width; events within it take the first free lane.
struct CalendarWeekPlacement: Identifiable {
    let event: AgendaEvent
    let minute: Int
    let duration: Int
    let lane: Int
    let lanes: Int
    var id: String { event.id }
    private struct Slot {
        let event: AgendaEvent
        let start: Int
        let end: Int
        let lane: Int
    }

    static func place(_ events: [AgendaEvent], on day: Date, calendar: Calendar = .current) -> [Self] {
        guard let dayEnd = calendar.date(byAdding: .day, value: 1, to: day) else { return [] }
        let sorted = events.sorted { $0.start < $1.start }
        var result: [Self] = []
        var group: [Slot] = []
        var groupEnd = 0
        var active: [(end: Int, lane: Int)] = []
        func flush() {
            let count = (group.map(\.lane).max() ?? -1) + 1
            result += group.map {
                Self(
                    event: $0.event, minute: $0.start, duration: $0.end - $0.start,
                    lane: $0.lane, lanes: count)
            }
            group.removeAll(keepingCapacity: true)
            active.removeAll(keepingCapacity: true)
        }
        for event in sorted {
            let start = max(day, event.start)
            let end = min(dayEnd, event.end)
            guard end > start else { continue }
            let startComponents = calendar.dateComponents([.hour, .minute], from: start)
            let startMinute = (startComponents.hour ?? 0) * 60 + (startComponents.minute ?? 0)
            let endComponents = calendar.dateComponents([.hour, .minute], from: end)
            let endMinute = end == dayEnd ? 24 * 60 : (endComponents.hour ?? 0) * 60 + (endComponents.minute ?? 0)
            if startMinute >= groupEnd && !group.isEmpty { flush() }
            active.removeAll { $0.end <= startMinute }
            let used = Set(active.map(\.lane))
            var lane = 0
            while used.contains(lane) { lane += 1 }
            group.append(Slot(event: event, start: startMinute, end: endMinute, lane: lane))
            active.append((endMinute, lane))
            groupEnd = max(groupEnd, endMinute)
        }
        if !group.isEmpty { flush() }
        return result
    }
}
