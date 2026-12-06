import Foundation

/// `sessions.waiting`: an agent session has been waiting for the person (a permission prompt or a question) for 2
/// hours, multiplied by the tuning factor.
public struct SessionsWaitingDetector: SentinelDetector {
    public let id = "sessions.waiting"
    public let area = SentinelArea.agentSessions

    public init() {}

    public func detect(_ snapshot: SentinelSnapshot, tuning: SentinelTuning) -> [SentinelCandidate] {
        let threshold = 2 * tuning.factor(for: id)
        return snapshot.sessions.compactMap { session in
            guard let since = session.attentionSince else { return nil }
            let waited = snapshot.hours(since: since)
            guard waited >= threshold else { return nil }
            return SentinelCandidate(
                detector: id, area: area,
                title: "\(session.title) has been waiting for you for \(SentinelWording.hours(waited))",
                evidence: [SentinelEvidence(kind: .sessionID, id: session.id)], severity: .medium,
                stateKey: SentinelWording.stamp(since))
        }
    }
}
