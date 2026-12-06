import Foundation

/// `projects.hub-stale`: a project's linked hub note has not changed for 14 days (multiplied by the tuning factor)
/// while one of the project's tickets changed in the last 7 days, so the hub likely no longer says where things are.
public struct ProjectsHubStaleDetector: SentinelDetector {
    public let id = "projects.hub-stale"
    public let area = SentinelArea.projects

    public init() {}

    public func detect(_ snapshot: SentinelSnapshot, tuning: SentinelTuning) -> [SentinelCandidate] {
        let threshold = 14 * tuning.factor(for: id)
        return snapshot.projects.compactMap { project in
            guard let hub = project.hubPath, let modified = project.hubModified else { return nil }
            let age = snapshot.days(since: modified)
            guard age >= threshold else { return nil }
            let recent = snapshot.tickets.filter { ticket in
                guard ticket.projectID == project.id, let updated = ticket.updatedAt else { return false }
                return updated > modified && snapshot.days(since: updated) <= 7
            }
            guard !recent.isEmpty else { return nil }
            let tickets = recent.count == 1 ? "a ticket" : "\(recent.count) tickets"
            return SentinelCandidate(
                detector: id, area: area,
                title:
                    "Hub note \(hub) has not changed for \(SentinelWording.days(age)) "
                    + "while \(tickets) of \(project.title) changed this week",
                evidence: [
                    SentinelEvidence(kind: .notePath, id: hub), SentinelEvidence(kind: .projectID, id: project.id),
                ],
                severity: .low, stateKey: SentinelWording.stamp(modified))
        }
    }
}
