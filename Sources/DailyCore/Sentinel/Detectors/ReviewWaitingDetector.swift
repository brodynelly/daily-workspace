import Foundation

/// `review.waiting`: a vault change the Assistant proposed has waited for review for 2 days, multiplied by the tuning
/// factor.
public struct ReviewWaitingDetector: SentinelDetector {
    public let id = "review.waiting"
    public let area = SentinelArea.reviewQueue

    public init() {}

    public func detect(_ snapshot: SentinelSnapshot, tuning: SentinelTuning) -> [SentinelCandidate] {
        let threshold = 2 * tuning.factor(for: id)
        return snapshot.pendingChanges.compactMap { change in
            let age = snapshot.days(since: change.proposedAt)
            guard age >= threshold else { return nil }
            return SentinelCandidate(
                detector: id, area: area,
                title: "A change to \(change.path) has waited for review for \(SentinelWording.days(age))",
                evidence: [
                    SentinelEvidence(kind: .changeID, id: change.id),
                    SentinelEvidence(kind: .notePath, id: change.path),
                ],
                severity: .low, stateKey: SentinelWording.stamp(change.proposedAt))
        }
    }
}
