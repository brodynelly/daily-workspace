import Foundation

@testable import DailyCore

// One planted hole and at least one clean decoy per catalog id (docs/SENTINEL.md, Detector catalog).
extension PlantedHoles {
    static var daily: [PlantedHoleCase] {
        let missing = SentinelSnapshot.DailyNote(path: todayPath, exists: false, dailySectionEmpty: false)
        let empty = SentinelSnapshot.DailyNote(path: todayPath, exists: true, dailySectionEmpty: true)
        let written = SentinelSnapshot.DailyNote(path: todayPath, exists: true, dailySectionEmpty: false)
        return [
            planted(
                "daily.missing", "no daily note at 14:00", snapshot([.dailyNote]) { $0.dailyNote = missing },
                holes: [[note(todayPath)]]),
            decoy("daily.missing", "note written", snapshot([.dailyNote]) { $0.dailyNote = written }),
            decoy(
                "daily.missing", "no note yet at 09:00",
                snapshot([.dailyNote], now: december(7, 9)) { $0.dailyNote = missing }),
            planted(
                "daily.empty", "empty daily section at 14:00", snapshot([.dailyNote]) { $0.dailyNote = empty },
                holes: [[note(todayPath)]]),
            decoy("daily.empty", "section written", snapshot([.dailyNote]) { $0.dailyNote = written }),
            decoy(
                "daily.empty", "still empty at 11:00",
                snapshot([.dailyNote], now: december(7, 11)) { $0.dailyNote = empty }),
        ]
    }

    static var inboxAndProjects: [PlantedHoleCase] {
        let ticket = ticketRecord("DW-7", project: "dw", status: "in_progress", updated: ago(days: 2))
        let oldOpen = ticketRecord("DW-8", project: "dw", status: "open", updated: ago(days: 10))
        func hub(_ modified: Date) -> SentinelSnapshot.Project {
            SentinelSnapshot.Project(
                id: "dw", title: "Daily Workspace", hubPath: "01-projects/dw/dw.md", hubModified: modified,
                readyCount: 1, inProgressCount: 1)
        }
        func projects(_ project: SentinelSnapshot.Project, _ tickets: [SentinelSnapshot.Ticket]) -> SentinelSnapshot {
            snapshot([.projects, .luuna]) {
                $0.projects = [project]
                $0.tickets = tickets
                $0.runtimeHealth = healthy
            }
        }
        return [
            planted(
                "inbox.stale", "inbox note untouched for 10 days",
                snapshot([.inbox]) {
                    $0.inboxNotes = [
                        .init(path: "00-inbox/old idea.md", modified: ago(days: 10)),
                        .init(path: "00-inbox/new idea.md", modified: ago(days: 1)),
                    ]
                }, holes: [[note("00-inbox/old idea.md")]]),
            decoy(
                "inbox.stale", "inbox notes touched this week",
                snapshot([.inbox]) {
                    $0.inboxNotes = [
                        .init(path: "00-inbox/old idea.md", modified: ago(days: 5)),
                        .init(path: "00-inbox/new idea.md", modified: ago(hours: 2)),
                    ]
                }),
            planted(
                "projects.hub-stale", "hub 20 days old while a ticket moved 2 days ago",
                projects(hub(ago(days: 20)), [ticket]), holes: [[note("01-projects/dw/dw.md"), project("dw")]]),
            decoy("projects.hub-stale", "hub touched 3 days ago", projects(hub(ago(days: 3)), [ticket])),
            decoy("projects.hub-stale", "old hub, no recent ticket change", projects(hub(ago(days: 20)), [oldOpen])),
        ]
    }

    static var calendarCases: [PlantedHoleCase] {
        func day(_ events: [SentinelSnapshot.Event]) -> SentinelSnapshot {
            snapshot([.calendar, .dailyNote]) { $0.events = events }
        }
        let allDay = SentinelSnapshot.Event(
            id: "holiday", title: "Holiday", start: december(8, 0), end: december(9, 0), isAllDay: true)
        return [
            planted(
                "calendar.overlap", "two timed events overlap tomorrow",
                day([
                    timed("design", december(8, 15), december(8, 16)),
                    timed("1on1", december(8, 15, 30), december(8, 16, 30)),
                ]),
                holes: [[event("design"), event("1on1")]]),
            decoy(
                "calendar.overlap", "back to back with a gap, plus an all-day event",
                day([
                    timed("design", december(8, 15), december(8, 16)),
                    timed("1on1", december(8, 16, 15), december(8, 17)), allDay,
                ])),
            planted(
                "calendar.unprepared", "an hour-long event today with no note",
                day([timed("budget", december(7, 16), december(7, 17), notePath: nil)]), holes: [[event("budget")]]),
            decoy(
                "calendar.unprepared", "linked, short or far away",
                day([
                    timed("budget", december(7, 16), december(7, 17)),
                    timed("coffee", december(7, 17, 15), december(7, 17, 30), notePath: nil),
                    timed("offsite", december(10, 10), december(10, 12), notePath: nil),
                ])),
            planted(
                "calendar.no-free-hour", "tomorrow has only 30-minute gaps between 09:00 and 18:00",
                day([
                    timed("morning", december(8, 9), december(8, 11, 30)),
                    timed("midday", december(8, 12), december(8, 14, 30)),
                    timed("afternoon", december(8, 15), december(8, 18)),
                ]), holes: [[event("morning"), event("midday"), event("afternoon")]]),
            decoy(
                "calendar.no-free-hour", "tomorrow keeps 90 free minutes",
                day([
                    timed("morning", december(8, 9), december(8, 11)),
                    timed("rest", december(8, 12, 30), december(8, 18)),
                ])),
        ]
    }

    static var luuna: [PlantedHoleCase] {
        func board(
            _ tickets: [SentinelSnapshot.Ticket], projects: [SentinelSnapshot.Project] = [busyProject("dw")],
            health: SentinelSnapshot.RuntimeHealth = healthy
        ) -> SentinelSnapshot {
            snapshot([.luuna]) {
                $0.tickets = tickets
                $0.projects = projects
                $0.runtimeHealth = health
            }
        }
        let fresh = ticketRecord("DW-1", project: "dw", status: "in_progress", updated: ago(days: 2))
        let quiet = SentinelSnapshot.Project(id: "lu", title: "Luuna", readyCount: 0, inProgressCount: 0)
        return [
            planted(
                "luuna.stalled", "in progress, unchanged for 10 days",
                board([ticketRecord("DW-2", project: "dw", status: "in_progress", updated: ago(days: 10)), fresh]),
                holes: [[ticket("DW-2"), project("dw")]]),
            decoy(
                "luuna.stalled", "in progress tickets moved recently; old ones are closed or blocked",
                board([
                    fresh, ticketRecord("DW-3", project: "dw", status: "closed", updated: ago(days: 40)),
                    ticketRecord("DW-4", project: "dw", status: "blocked", updated: ago(days: 40)),
                ])),
            planted(
                "luuna.nothing-ready", "open tickets, none ready or in progress",
                board(
                    [fresh, ticketRecord("LU-1", project: "lu", status: "blocked", updated: ago(days: 1))],
                    projects: [busyProject("dw"), quiet]), holes: [[project("lu")]]),
            decoy(
                "luuna.nothing-ready", "quiet project has only closed tickets",
                board(
                    [fresh, ticketRecord("LU-1", project: "lu", status: "closed", updated: ago(days: 1))],
                    projects: [busyProject("dw"), quiet])),
            planted(
                "luuna.unhealthy", "lu health is not ok",
                board([fresh], health: .init(ok: false, detail: "store unreachable")), holes: [[project("runtime")]]),
            decoy("luuna.unhealthy", "lu health is ok", board([fresh])),
        ]
    }
}
