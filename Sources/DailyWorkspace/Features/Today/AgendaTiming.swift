import Foundation

/// Where an event of today's agenda sits against the clock: over, happening now, or the next one to start.
/// Presentation only, from the event's own start and end; it never changes an event or its calendar.
enum AgendaTiming: Equatable {
    /// It ended before now: its row is drawn quieter, as a past event in Things or Fantastical.
    case past
    /// It started and has not ended.
    case now
    /// The first timed event that starts after now, with the whole minutes until it starts.
    case next(minutes: Int)

    /// Each timed event's timing at `now`, by event id. All-day events have none: they are neither over nor next.
    /// Only one event is `next`: the earliest start after now (the first listed on a tie).
    static func classify(_ events: [AgendaEvent], now: Date) -> [String: AgendaTiming] {
        var timings: [String: AgendaTiming] = [:]
        let timed = events.filter { !$0.isAllDay }
        for event in timed {
            if event.end <= now {
                timings[event.id] = .past
            } else if event.start <= now {
                timings[event.id] = .now
            }
        }
        let upcoming = timed.filter { $0.start > now }
        if let next = upcoming.min(by: { $0.start < $1.start }) {
            let minutes = Int((next.start.timeIntervalSince(now) / 60).rounded(.up))
            timings[next.id] = .next(minutes: max(1, minutes))
        }
        return timings
    }

    /// The words beside the event: "Now", "Next · in 25 min", "Next · in 1 hr 5 min". Nil for a past event, whose
    /// quieter ink says it.
    var label: String? {
        switch self {
        case .past: return nil
        case .now: return "Now"
        case .next(let minutes): return "Next · in \(Self.duration(minutes))"
        }
    }

    /// What VoiceOver adds after the event: "ended", "happening now", "next, in 25 minutes".
    var spoken: String {
        switch self {
        case .past: return "ended"
        case .now: return "happening now"
        case .next(let minutes):
            let hours = minutes / 60
            let rest = minutes % 60
            var parts: [String] = []
            if hours > 0 { parts.append(hours == 1 ? "1 hour" : "\(hours) hours") }
            if rest > 0 || hours == 0 { parts.append(rest == 1 ? "1 minute" : "\(rest) minutes") }
            return "next, in " + parts.joined(separator: " ")
        }
    }

    /// "25 min", "1 hr", "2 hr 5 min".
    static func duration(_ minutes: Int) -> String {
        let hours = minutes / 60
        let rest = minutes % 60
        switch (hours, rest) {
        case (0, _): return "\(rest) min"
        case (_, 0): return "\(hours) hr"
        default: return "\(hours) hr \(rest) min"
        }
    }
}
