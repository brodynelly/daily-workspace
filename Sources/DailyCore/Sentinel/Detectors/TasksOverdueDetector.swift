import Foundation

/// `tasks.overdue`: a local task or a reminder due before today. The tuning factor multiplies the one day it must be
/// overdue by, rounded up, so a stricter detector waits longer.
public struct TasksOverdueDetector: SentinelDetector {
    public let id = "tasks.overdue"
    public let area = SentinelArea.tasks
    /// Local tasks and Reminders are read separately, so a failed Reminders read never resolves a reminder finding.
    public let areas: [SentinelArea] = [.tasks, .reminders]

    public init() {}

    public func detect(_ snapshot: SentinelSnapshot, tuning: SentinelTuning) -> [SentinelCandidate] {
        let minimumDays = Int(tuning.factor(for: id).rounded(.up))
        return snapshot.loops.compactMap { loop in
            guard let due = loop.due, snapshot.calendarDays(since: due) >= minimumDays else { return nil }
            let kind: SentinelEvidence.Kind = loop.source == .task ? .taskID : .reminderID
            let noun = loop.source == .task ? "Task" : "Reminder"
            let area: SentinelArea = loop.source == .task ? .tasks : .reminders
            return SentinelCandidate(
                detector: id, area: area, title: "\(noun) “\(loop.title)” was due \(snapshot.dayText(due))",
                evidence: [SentinelEvidence(kind: kind, id: loop.id)], severity: .medium,
                stateKey: SentinelWording.stamp(due))
        }
    }
}
