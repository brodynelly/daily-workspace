import Foundation

/// `daily.missing`: today's daily note does not exist after 10:00 (the hour is multiplied by the tuning factor).
public struct DailyMissingDetector: SentinelDetector {
    public let id = "daily.missing"
    public let area = SentinelArea.dailyNote

    public init() {}

    public func detect(_ snapshot: SentinelSnapshot, tuning: SentinelTuning) -> [SentinelCandidate] {
        guard let note = snapshot.dailyNote, !note.exists,
            snapshot.now >= snapshot.today(atHour: 10 * tuning.factor(for: id))
        else { return [] }
        let candidate = SentinelCandidate(
            detector: id, area: area, title: "Today's note \(note.path) has not been started",
            evidence: [SentinelEvidence(kind: .notePath, id: note.path)], severity: .medium,
            stateKey: snapshot.dayText(snapshot.now))
        return [candidate]
    }
}
