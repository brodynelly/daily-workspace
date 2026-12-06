import Foundation

/// `calendar.overlap`: two timed events during today or tomorrow overlap (an overnight event that started yesterday
/// counts), and the overlap has not passed yet.
/// There is no time threshold to tune; "Not a hole" on a pair hides that pair until either event moves.
public struct CalendarOverlapDetector: SentinelDetector {
    public let id = "calendar.overlap"
    public let area = SentinelArea.calendar

    public init() {}

    public func detect(_ snapshot: SentinelSnapshot, tuning: SentinelTuning) -> [SentinelCandidate] {
        let from = snapshot.startOfToday
        let until = snapshot.startOfDay(offset: 2)
        let timed = snapshot.events.filter { event in
            !event.isAllDay && event.end > event.start && event.end > from && event.start < until
        }
        let events = timed.sorted { ($0.start, $0.id) < ($1.start, $1.id) }
        var candidates: [SentinelCandidate] = []
        for (index, first) in events.enumerated() {
            for second in events[(index + 1)...] {
                guard second.start < first.end else { break }
                guard first.id != second.id, min(first.end, second.end) > snapshot.now else { continue }
                candidates.append(candidate(first, second, in: snapshot))
            }
        }
        return candidates
    }

    private func candidate(
        _ first: SentinelSnapshot.Event, _ second: SentinelSnapshot.Event, in snapshot: SentinelSnapshot
    ) -> SentinelCandidate {
        let when = "\(snapshot.dayText(second.start)) at \(snapshot.clockText(second.start))"
        let times = [first.start, first.end, second.start, second.end].map(SentinelWording.stamp)
        let evidence = [
            SentinelEvidence(kind: .eventID, id: first.id),
            SentinelEvidence(kind: .eventID, id: second.id),
        ]
        return SentinelCandidate(
            detector: id, area: area, title: "“\(first.title)” and “\(second.title)” overlap on \(when)",
            evidence: evidence, severity: .high, stateKey: times.joined(separator: "|"))
    }
}
