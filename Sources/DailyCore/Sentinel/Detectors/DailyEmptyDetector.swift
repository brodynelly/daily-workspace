import Foundation

/// `daily.empty`: today's daily note exists but its daily section is still empty after 12:00 (the hour is multiplied
/// by the tuning factor).
public struct DailyEmptyDetector: SentinelDetector {
    public let id = "daily.empty"
    public let area = SentinelArea.dailyNote

    public init() {}

    public func detect(_ snapshot: SentinelSnapshot, tuning: SentinelTuning) -> [SentinelCandidate] {
        guard let note = snapshot.dailyNote, note.exists, note.dailySectionEmpty,
            snapshot.now >= snapshot.today(atHour: 12 * tuning.factor(for: id))
        else { return [] }
        let candidate = SentinelCandidate(
            detector: id, area: area, title: "Today's note \(note.path) has nothing in its daily section yet",
            evidence: [SentinelEvidence(kind: .notePath, id: note.path)], severity: .low,
            stateKey: snapshot.dayText(snapshot.now))
        return [candidate]
    }
}
