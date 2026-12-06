import Foundation

/// `luuna.nothing-ready`: a project has open tickets but none ready and none in progress, so nothing can move until a
/// blocker clears. Ready and in-progress counts come from the project when the snapshot builder set them, otherwise
/// from the tickets' runtime statuses (`open` is ready, `blocked` is open but not ready). No threshold to tune.
public struct LuunaNothingReadyDetector: SentinelDetector {
    public let id = "luuna.nothing-ready"
    public let area = SentinelArea.luuna
    /// The Missions status of a closed ticket (Luuna ADR 0082).
    static let closed = "closed"
    /// An open ticket with no open blocker; the runtime reports a blocked one as `blocked`.
    static let readyStatus = "open"

    public init() {}

    public func detect(_ snapshot: SentinelSnapshot, tuning: SentinelTuning) -> [SentinelCandidate] {
        snapshot.projects.compactMap { project in
            let open = snapshot.tickets.filter { $0.projectID == project.id && $0.status != Self.closed }
            guard !open.isEmpty else { return nil }
            let ready = project.readyCount ?? open.filter { $0.status == Self.readyStatus }.count
            let working = project.inProgressCount ?? open.filter { $0.status == LuunaStalledDetector.inProgress }.count
            guard ready == 0, working == 0 else { return nil }
            let count = open.count == 1 ? "1 open ticket" : "\(open.count) open tickets"
            let state = open.map { "\($0.id):\($0.status)" }.sorted()
            return SentinelCandidate(
                detector: id, area: area,
                title: "\(project.title) has \(count) but none ready or in progress",
                evidence: [SentinelEvidence(kind: .projectID, id: project.id)], severity: .low,
                stateKey: state.joined(separator: "|"))
        }
    }
}
