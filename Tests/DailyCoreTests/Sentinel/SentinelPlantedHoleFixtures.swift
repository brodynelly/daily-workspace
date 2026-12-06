import Foundation

@testable import DailyCore

/// One planted-hole eval case: a snapshot that is clean except for the holes it plants for one detector (none for a
/// decoy). Every other area in it is clean too, so any candidate that matches no planted hole is a false positive.
struct PlantedHoleCase: Sendable {
    enum Kind: String, Sendable { case planted, decoy }

    var detector: String
    var name: String
    var kind: Kind
    var snapshot: SentinelSnapshot
    /// The evidence each planted hole must cite; empty for a decoy.
    var holes: [Set<SentinelEvidence>]
}

/// Planted-hole fixtures for every catalog id in docs/SENTINEL.md. "Now" is Monday 2026-12-07 14:00 UTC, past the
/// 10:00 and 12:00 daily-note thresholds. Decoys sit just on the clean side of each rule.
enum PlantedHoles {
    static let catalog = [
        "daily.missing", "daily.empty", "inbox.stale", "calendar.overlap", "calendar.unprepared",
        "calendar.no-free-hour", "luuna.stalled", "luuna.nothing-ready", "luuna.unhealthy", "projects.hub-stale",
        "commitments.loose-end", "tasks.overdue", "sessions.waiting", "review.waiting",
    ]

    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    static let now = december(7, 14)
    static let todayPath = "Daily/2026-12-07.md"

    static var all: [PlantedHoleCase] {
        daily + inboxAndProjects + calendarCases + luuna + commitments + loopsSessionsAndReview
    }

    // MARK: - Helpers

    static func december(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    static func ago(days: Double = 0, hours: Double = 0) -> Date {
        now.addingTimeInterval(-(days * 86_400 + hours * 3_600))
    }

    static func snapshot(
        _ areas: [SentinelArea], now: Date = PlantedHoles.now, _ fill: (inout SentinelSnapshot) -> Void = { _ in }
    ) -> SentinelSnapshot {
        var snapshot = SentinelSnapshot(
            now: now, calendar: calendar,
            sources: Dictionary(uniqueKeysWithValues: areas.map { ($0, SentinelSnapshot.SourceState.available) }))
        fill(&snapshot)
        return snapshot
    }

    static func planted(
        _ detector: String, _ name: String, _ snapshot: SentinelSnapshot, holes: [Set<SentinelEvidence>]
    ) -> PlantedHoleCase {
        PlantedHoleCase(detector: detector, name: name, kind: .planted, snapshot: snapshot, holes: holes)
    }

    static func decoy(_ detector: String, _ name: String, _ snapshot: SentinelSnapshot) -> PlantedHoleCase {
        PlantedHoleCase(detector: detector, name: name, kind: .decoy, snapshot: snapshot, holes: [])
    }

    static func note(_ path: String) -> SentinelEvidence { SentinelEvidence(kind: .notePath, id: path) }
    static func event(_ id: String) -> SentinelEvidence { SentinelEvidence(kind: .eventID, id: id) }
    static func ticket(_ id: String) -> SentinelEvidence { SentinelEvidence(kind: .ticketID, id: id) }
    static func project(_ id: String) -> SentinelEvidence { SentinelEvidence(kind: .projectID, id: id) }

    /// A timed event with a linked note, so only the rule under test can fire on it.
    static func timed(
        _ id: String, _ start: Date, _ end: Date, notePath: String? = "Meetings/prep.md"
    ) -> SentinelSnapshot.Event {
        SentinelSnapshot.Event(
            id: id, title: "Event \(id)", start: start, end: end, isAllDay: false, notePath: notePath)
    }

    static let healthy = SentinelSnapshot.RuntimeHealth(ok: true, detail: "ok")

    /// A project with ready and in-progress work and no hub note.
    static func busyProject(_ id: String) -> SentinelSnapshot.Project {
        SentinelSnapshot.Project(id: id, title: "Project \(id)", readyCount: 1, inProgressCount: 1)
    }

    static func ticketRecord(
        _ id: String, project: String, status: String, updated: Date
    ) -> SentinelSnapshot.Ticket {
        SentinelSnapshot.Ticket(
            id: id, projectID: project, title: "Ticket \(id)", status: status, updatedAt: updated, revision: 3)
    }

    // MARK: - A clean day

    /// Every area available and nothing wrong anywhere.
    static var cleanDay: SentinelSnapshot {
        snapshot(SentinelArea.allCases) {
            $0.dailyNote = SentinelSnapshot.DailyNote(path: todayPath, exists: true, dailySectionEmpty: false)
            $0.inboxNotes = [.init(path: "00-inbox/fresh idea.md", modified: ago(days: 1))]
            $0.events = [
                timed("standup", december(8, 9), december(8, 9, 30)),
                timed("review", december(8, 13), december(8, 14)),
            ]
            $0.tickets = [ticketRecord("DW-1", project: "dw", status: "in_progress", updated: ago(days: 1))]
            $0.projects = [
                SentinelSnapshot.Project(
                    id: "dw", title: "Daily Workspace", hubPath: "01-projects/dw/dw.md", hubModified: ago(days: 2),
                    readyCount: 2, inProgressCount: 1)
            ]
            $0.runtimeHealth = healthy
            $0.recentDailyNotes = [
                .init(path: "Daily/2026-12-05.md", date: december(5, 0), text: "Long run by the river."),
                .init(path: "Daily/2026-12-06.md", date: december(6, 0), text: "Cooked dinner for friends."),
            ]
            $0.loops = [.init(id: "task-later", source: .task, title: "Renew passport", due: december(20, 9))]
            $0.sessions = [.init(id: "session-busy", title: "Refactor", attentionSince: nil)]
            $0.pendingChanges = [.init(id: "change-new", path: "00-inbox/fresh idea.md", proposedAt: ago(hours: 3))]
        }
    }
}
