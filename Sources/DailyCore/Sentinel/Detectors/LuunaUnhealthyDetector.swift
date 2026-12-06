import Foundation

/// `luuna.unhealthy`: the runtime answered `lu health` with a status other than ok. A runtime that could not be read
/// at all leaves its source unavailable instead (no finding). No threshold to tune. Health is its own area
/// (`.runtime`), so an unhealthy runtime whose tickets were not read never counts as a checked ticket board; a
/// snapshot without `.runtime` (older fixtures) reports under `.luuna`.
public struct LuunaUnhealthyDetector: SentinelDetector {
    public let id = "luuna.unhealthy"
    public let area = SentinelArea.runtime
    public let areas: [SentinelArea] = [.runtime, .luuna]
    /// `luuna.unhealthy` cites this pseudo project id, since health belongs to the runtime, not a project.
    public static let runtimeID = "runtime"

    public init() {}

    public func detect(_ snapshot: SentinelSnapshot, tuning: SentinelTuning) -> [SentinelCandidate] {
        guard let health = snapshot.runtimeHealth, !health.ok else { return [] }
        let detail = SentinelWording.snippet(health.detail, limit: 80)
        let title = detail.isEmpty ? "The Luuna runtime is not healthy" : "The Luuna runtime reports “\(detail)”"
        let reported: SentinelArea = snapshot.isAvailable(.runtime) ? .runtime : .luuna
        let candidate = SentinelCandidate(
            detector: id, area: reported, title: title,
            evidence: [SentinelEvidence(kind: .projectID, id: Self.runtimeID)], severity: .high,
            stateKey: health.detail)
        return [candidate]
    }
}
