import Foundation

/// `inbox.stale`: an inbox note unmodified for 7 days (low), or for 30 days (high). Both thresholds are multiplied by
/// the tuning factor.
public struct InboxStaleDetector: SentinelDetector {
    public let id = "inbox.stale"
    public let area = SentinelArea.inbox

    public init() {}

    public func detect(_ snapshot: SentinelSnapshot, tuning: SentinelTuning) -> [SentinelCandidate] {
        let factor = tuning.factor(for: id)
        return snapshot.inboxNotes.compactMap { note in
            let age = snapshot.days(since: note.modified)
            guard age >= 7 * factor else { return nil }
            let severity: SentinelSeverity = age >= 30 * factor ? .high : .low
            return SentinelCandidate(
                detector: id, area: area,
                title: "Inbox note \(note.path) has not been touched for \(SentinelWording.days(age))",
                evidence: [SentinelEvidence(kind: .notePath, id: note.path)], severity: severity,
                stateKey: "\(SentinelWording.stamp(note.modified))|\(severity.rawValue)")
        }
    }
}
