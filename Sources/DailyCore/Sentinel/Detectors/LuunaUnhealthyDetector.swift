import Foundation

/// `luuna.unhealthy`: the runtime answered `lu health` with a status other than ok. A runtime that could not be read
/// at all leaves the Luuna source unavailable instead (no finding). No threshold to tune.
public struct LuunaUnhealthyDetector: SentinelDetector {
    public let id = "luuna.unhealthy"
    public let area = SentinelArea.luuna
    /// `luuna.unhealthy` cites this pseudo project id, since health belongs to the runtime, not a project.
    public static let runtimeID = "runtime"

    public init() {}

    public func detect(_ snapshot: SentinelSnapshot, tuning: SentinelTuning) -> [SentinelCandidate] {
        guard let health = snapshot.runtimeHealth, !health.ok else { return [] }
        let detail = SentinelWording.snippet(health.detail, limit: 80)
        let title = detail.isEmpty ? "The Luuna runtime is not healthy" : "The Luuna runtime reports “\(detail)”"
        let candidate = SentinelCandidate(
            detector: id, area: area, title: title,
            evidence: [SentinelEvidence(kind: .projectID, id: Self.runtimeID)], severity: .high,
            stateKey: health.detail)
        return [candidate]
    }
}
