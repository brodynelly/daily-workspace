import Foundation

/// `calendar.unprepared`: a timed event starting in the next 24 hours, lasting 30 minutes or more, with no linked note.
/// The tuning factor multiplies the minimum length, so a stricter detector only flags longer events. A missing link
/// means something only when the notes were read, so nothing is reported unless the daily note source is available.
public struct CalendarUnpreparedDetector: SentinelDetector {
    public let id = "calendar.unprepared"
    public let area = SentinelArea.calendar

    public init() {}

    public func detect(_ snapshot: SentinelSnapshot, tuning: SentinelTuning) -> [SentinelCandidate] {
        guard snapshot.isAvailable(.dailyNote) else { return [] }
        let horizon = snapshot.now.addingTimeInterval(24 * 3_600)
        let minimum = 30 * 60 * tuning.factor(for: id)
        let events = snapshot.events.filter { event in
            let length = event.end.timeIntervalSince(event.start)
            let upcoming = event.start > snapshot.now && event.start <= horizon
            return !event.isAllDay && event.notePath == nil && upcoming && length >= minimum
        }
        return events.sorted { ($0.start, $0.id) < ($1.start, $1.id) }.map { event in
            let when = "\(snapshot.dayText(event.start)) at \(snapshot.clockText(event.start))"
            return SentinelCandidate(
                detector: id, area: area, title: "“\(event.title)” on \(when) has no linked note",
                evidence: [SentinelEvidence(kind: .eventID, id: event.id)], severity: .low,
                stateKey: "\(SentinelWording.stamp(event.start))|\(SentinelWording.stamp(event.end))")
        }
    }
}
