import Foundation

@testable import DailyCore

extension PlantedHoles {
    static var commitments: [PlantedHoleCase] {
        let promise = SentinelSnapshot.DailyText(
            path: "Daily/2026-12-03.md", date: december(3, 0),
            text: "Call with Priya went well. I'll send the vendor contract draft to Priya by Friday.")
        let quietDays = [
            SentinelSnapshot.DailyText(path: "Daily/2026-12-04.md", date: december(4, 0), text: "Gym, then groceries."),
            SentinelSnapshot.DailyText(path: "Daily/2026-12-06.md", date: december(6, 0), text: "Garden shed roof."),
        ]
        let keptPromise = SentinelSnapshot.DailyText(
            path: "Daily/2026-12-05.md", date: december(5, 0), text: "Sent the vendor contract draft to Priya.")
        let todaysPromise = SentinelSnapshot.DailyText(
            path: todayPath, date: december(7, 0), text: "I'll send the slides to Marco.")
        func notes(_ texts: [SentinelSnapshot.DailyText]) -> SentinelSnapshot {
            snapshot([.commitments]) { $0.recentDailyNotes = texts.sorted { $0.date < $1.date } }
        }
        return [
            planted(
                "commitments.loose-end", "a promise 4 days old never mentioned again", notes([promise] + quietDays),
                holes: [[note("Daily/2026-12-03.md")]]),
            decoy(
                "commitments.loose-end", "the promise was followed up two days later",
                notes([promise, keptPromise] + quietDays)),
            decoy("commitments.loose-end", "a promise made today", notes(quietDays + [todaysPromise])),
        ]
    }

    static var loopsSessionsAndReview: [PlantedHoleCase] {
        typealias Loop = SentinelSnapshot.Loop
        let later = Loop(id: "task-later", source: .task, title: "Renew passport", due: december(20, 9))
        return [
            planted(
                "tasks.overdue", "a task and a reminder due before today",
                snapshot([.tasks, .reminders]) {
                    $0.loops = [
                        Loop(id: "task-1", source: .task, title: "File expenses", due: december(4, 17)),
                        Loop(id: "rem-1", source: .reminder, title: "Call the bank", due: december(5, 9)), later,
                    ]
                },
                holes: [
                    [SentinelEvidence(kind: .taskID, id: "task-1")],
                    [SentinelEvidence(kind: .reminderID, id: "rem-1")],
                ]),
            decoy(
                "tasks.overdue", "due earlier today, later or never",
                snapshot([.tasks, .reminders]) {
                    $0.loops = [
                        Loop(id: "rem-today", source: .reminder, title: "Water plants", due: december(7, 9)), later,
                        Loop(id: "task-undated", source: .task, title: "Someday: learn piano", due: nil),
                    ]
                }),
            planted(
                "sessions.waiting", "a session waiting 3 hours",
                snapshot([.agentSessions]) {
                    $0.sessions = [
                        .init(id: "session-1", title: "Fix the build", attentionSince: ago(hours: 3)),
                        .init(id: "session-2", title: "Refactor", attentionSince: nil),
                    ]
                }, holes: [[SentinelEvidence(kind: .sessionID, id: "session-1")]]),
            decoy(
                "sessions.waiting", "waiting 30 minutes or working",
                snapshot([.agentSessions]) {
                    $0.sessions = [
                        .init(id: "session-1", title: "Fix the build", attentionSince: ago(hours: 0.5)),
                        .init(id: "session-2", title: "Refactor", attentionSince: nil),
                    ]
                }),
            planted(
                "review.waiting", "a vault change waiting 3 days",
                snapshot([.reviewQueue]) {
                    $0.pendingChanges = [.init(id: "change-1", path: "00-inbox/plan.md", proposedAt: ago(days: 3))]
                },
                holes: [[SentinelEvidence(kind: .changeID, id: "change-1"), note("00-inbox/plan.md")]]),
            decoy(
                "review.waiting", "a vault change proposed yesterday",
                snapshot([.reviewQueue]) {
                    $0.pendingChanges = [.init(id: "change-1", path: "00-inbox/plan.md", proposedAt: ago(days: 1))]
                }),
        ]
    }
}
