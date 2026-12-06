import Foundation

/// `luuna.stalled`: a ticket whose runtime status is `in_progress` has not changed for 7 days (multiplied by the tuning
/// factor). The status word is shown verbatim; a run's state is never read as the ticket's status.
public struct LuunaStalledDetector: SentinelDetector {
    public let id = "luuna.stalled"
    public let area = SentinelArea.luuna
    /// The Missions status of a ticket someone is working on (Luuna ADR 0082).
    static let inProgress = "in_progress"

    public init() {}

    public func detect(_ snapshot: SentinelSnapshot, tuning: SentinelTuning) -> [SentinelCandidate] {
        let threshold = 7 * tuning.factor(for: id)
        return snapshot.tickets.compactMap { ticket in
            guard ticket.status == Self.inProgress, let updated = ticket.updatedAt else { return nil }
            let age = snapshot.days(since: updated)
            guard age >= threshold else { return nil }
            let title =
                "Ticket \(ticket.id) “\(ticket.title)” has been \(ticket.status) "
                + "with no change for \(SentinelWording.days(age))"
            let revision = ticket.revision.map { String($0) } ?? "-"
            return SentinelCandidate(
                detector: id, area: area, title: title,
                evidence: [
                    SentinelEvidence(kind: .ticketID, id: ticket.id),
                    SentinelEvidence(kind: .projectID, id: ticket.projectID),
                ],
                severity: .medium, stateKey: "\(ticket.status)|\(revision)|\(SentinelWording.stamp(updated))")
        }
    }
}
