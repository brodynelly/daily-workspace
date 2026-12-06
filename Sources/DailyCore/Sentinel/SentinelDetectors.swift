import Foundation

/// The detector catalog, in the order findings are listed. Each detector lives in its own file under
/// `Sentinel/Detectors/` with its tests in `DailyCoreTests/Sentinel/`.
public enum SentinelDetectors {
    public static let all: [any SentinelDetector] = [
        DailyMissingDetector(),
        DailyEmptyDetector(),
        InboxStaleDetector(),
        CalendarOverlapDetector(),
        CalendarUnpreparedDetector(),
        CalendarNoFreeHourDetector(),
        LuunaStalledDetector(),
        LuunaNothingReadyDetector(),
        LuunaUnhealthyDetector(),
        ProjectsHubStaleDetector(),
        CommitmentsLooseEndDetector(),
        TasksOverdueDetector(),
        SessionsWaitingDetector(),
        ReviewWaitingDetector(),
    ]

    /// Every detector's candidates for one snapshot, skipping areas whose source was not read and anything uncited.
    public static func candidates(
        in snapshot: SentinelSnapshot, tuning: SentinelTuning, detectors: [any SentinelDetector] = all
    ) -> [SentinelCandidate] {
        detectors
            .filter { $0.areas.contains(where: snapshot.isAvailable) }
            .flatMap { $0.detect(snapshot, tuning: tuning) }
            .filter { $0.isCited && snapshot.isAvailable($0.area) }
    }
}
