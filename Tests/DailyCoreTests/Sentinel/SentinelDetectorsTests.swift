import XCTest

@testable import DailyCore

/// Each detector's own rules beyond the planted-hole evals: tuning, severity, wording and state keys. Fixtures reuse
/// `PlantedHoles` (now is 2026-12-07 14:00 UTC).
final class SentinelDetectorsTests: XCTestCase {
    private typealias Holes = PlantedHoles
    private let strict = SentinelTuning(levels: [
        "daily.missing": 3, "inbox.stale": 3, "calendar.unprepared": 3, "calendar.no-free-hour": 3,
        "luuna.stalled": 3, "projects.hub-stale": 3, "commitments.loose-end": 3, "tasks.overdue": 3,
        "sessions.waiting": 3, "review.waiting": 3,
    ])

    func testCatalogOrderAndIdsAreStable() {
        XCTAssertEqual(SentinelDetectors.all.map(\.id), Holes.catalog)
    }

    func testDailyMissingWaitsLongerWhenTuned() {
        let snapshot = Holes.snapshot([.dailyNote]) {
            $0.dailyNote = .init(path: Holes.todayPath, exists: false, dailySectionEmpty: false)
        }
        let found = DailyMissingDetector().detect(snapshot, tuning: SentinelTuning())
        XCTAssertEqual(found.map(\.severity), [.medium])
        XCTAssertEqual(found.first?.title, "Today's note Daily/2026-12-07.md has not been started")
        XCTAssertEqual(DailyMissingDetector().detect(snapshot, tuning: strict), [], "10:00 × 3 is past today")
    }

    func testInboxStaleTurnsHighAfterThirtyDays() {
        let snapshot = Holes.snapshot([.inbox]) {
            $0.inboxNotes = [
                .init(path: "00-inbox/a.md", modified: Holes.ago(days: 8)),
                .init(path: "00-inbox/b.md", modified: Holes.ago(days: 31)),
            ]
        }
        let found = InboxStaleDetector().detect(snapshot, tuning: SentinelTuning())
        XCTAssertEqual(found.map(\.severity), [.low, .high])
        XCTAssertEqual(found.first?.title, "Inbox note 00-inbox/a.md has not been touched for 8 days")
        XCTAssertNotEqual(found[0].stateKey, found[1].stateKey)
        let tuned = InboxStaleDetector().detect(snapshot, tuning: strict)
        XCTAssertEqual(tuned.map(\.evidence.first?.id), ["00-inbox/b.md"], "7 × 3 = 21 days")
        XCTAssertEqual(tuned.map(\.severity), [.low], "30 × 3 = 90 days for high")
    }

    func testOverlapIgnoresPairsThatAlreadyEnded() {
        let snapshot = Holes.snapshot([.calendar]) {
            $0.events = [
                Holes.timed("early", Holes.december(7, 9), Holes.december(7, 10)),
                Holes.timed("earlier", Holes.december(7, 9, 30), Holes.december(7, 11)),
                Holes.timed("later", Holes.december(7, 15), Holes.december(7, 16)),
                Holes.timed("overlapping", Holes.december(7, 15, 45), Holes.december(7, 17)),
            ]
        }
        let found = CalendarOverlapDetector().detect(snapshot, tuning: SentinelTuning())
        XCTAssertEqual(found.map { Set($0.evidence.map(\.id)) }, [["later", "overlapping"]])
        XCTAssertEqual(found.first?.title, "“Event later” and “Event overlapping” overlap on 2026-12-07 at 15:45")
    }

    func testOverlapIncludesAnOvernightEventFromYesterday() {
        let snapshot = Holes.snapshot([.calendar]) {
            $0.events = [
                Holes.timed("night-shift", Holes.december(6, 22), Holes.december(7, 15)),
                Holes.timed("lunch", Holes.december(7, 14, 30), Holes.december(7, 15, 30)),
            ]
        }
        let found = CalendarOverlapDetector().detect(snapshot, tuning: SentinelTuning())
        XCTAssertEqual(found.map { Set($0.evidence.map(\.id)) }, [["night-shift", "lunch"]])
    }

    func testUnpreparedNeedsLongerEventsWhenTuned() {
        var snapshot = Holes.snapshot([.calendar, .dailyNote]) {
            $0.events = [Holes.timed("budget", Holes.december(7, 16), Holes.december(7, 17), notePath: nil)]
        }
        XCTAssertEqual(CalendarUnpreparedDetector().detect(snapshot, tuning: SentinelTuning()).count, 1)
        XCTAssertEqual(CalendarUnpreparedDetector().detect(snapshot, tuning: strict), [], "30 × 3 = 90 minutes")
        snapshot.sources[.dailyNote] = .unavailable("not read")
        XCTAssertEqual(
            CalendarUnpreparedDetector().detect(snapshot, tuning: SentinelTuning()), [], "no notes read, no verdict")
    }

    func testNoFreeHourOnlyLooksAtWhatIsLeftOfToday() {
        let snapshot = Holes.snapshot([.calendar]) {
            $0.events = [
                Holes.timed("morning", Holes.december(7, 9), Holes.december(7, 13, 45)),
                Holes.timed("afternoon", Holes.december(7, 14, 30), Holes.december(7, 18)),
            ]
        }
        let found = CalendarNoFreeHourDetector().detect(snapshot, tuning: SentinelTuning())
        XCTAssertEqual(found.map { $0.evidence.map(\.id) }, [["afternoon"]], "the morning is over at 14:00")
        XCTAssertEqual(found.first?.title, "No free hour between 09:00 and 18:00 today (2026-12-07)")
        XCTAssertEqual(CalendarNoFreeHourDetector().detect(snapshot, tuning: strict), [], "20 free minutes are enough")
        let late = Holes.snapshot([.calendar], now: Holes.december(7, 17, 30)) { $0.events = snapshot.events }
        XCTAssertEqual(CalendarNoFreeHourDetector().detect(late, tuning: SentinelTuning()), [], "too late to plan")
    }

    func testStalledShowsTheStatusVerbatimAndTracksRevisions() {
        var ticket = Holes.ticketRecord("DW-2", project: "dw", status: "in_progress", updated: Holes.ago(days: 9))
        let snapshot = Holes.snapshot([.luuna]) { $0.tickets = [ticket] }
        let found = LuunaStalledDetector().detect(snapshot, tuning: SentinelTuning())
        XCTAssertEqual(found.first?.title, "Ticket DW-2 “Ticket DW-2” has been in_progress with no change for 9 days")
        ticket.revision = 4
        let moved = LuunaStalledDetector().detect(Holes.snapshot([.luuna]) { $0.tickets = [ticket] }, tuning: .init())
        XCTAssertEqual(moved.first?.identity, found.first?.identity)
        XCTAssertNotEqual(moved.first?.fingerprint, found.first?.fingerprint)
        XCTAssertEqual(LuunaStalledDetector().detect(snapshot, tuning: strict), [], "7 × 3 = 21 days")
    }

    func testNothingReadyCountsStatusesWhenTheProjectHasNoCounts() {
        let blocked = Holes.ticketRecord("LU-1", project: "lu", status: "blocked", updated: Holes.ago(days: 1))
        let open = Holes.ticketRecord("LU-2", project: "lu", status: "open", updated: Holes.ago(days: 1))
        func snapshot(_ tickets: [SentinelSnapshot.Ticket]) -> SentinelSnapshot {
            Holes.snapshot([.luuna]) {
                $0.projects = [.init(id: "lu", title: "Luuna")]
                $0.tickets = tickets
            }
        }
        let found = LuunaNothingReadyDetector().detect(snapshot([blocked]), tuning: SentinelTuning())
        XCTAssertEqual(found.first?.title, "Luuna has 1 open ticket but none ready or in progress")
        XCTAssertEqual(LuunaNothingReadyDetector().detect(snapshot([blocked, open]), tuning: SentinelTuning()), [])
    }

    func testUnhealthyQuotesTheRuntime() {
        let snapshot = Holes.snapshot([.luuna]) { $0.runtimeHealth = .init(ok: false, detail: "degraded") }
        let found = LuunaUnhealthyDetector().detect(snapshot, tuning: SentinelTuning())
        XCTAssertEqual(found.first?.title, "The Luuna runtime reports “degraded”")
        XCTAssertEqual(found.first?.evidence, [SentinelEvidence(kind: .projectID, id: "runtime")])
        XCTAssertEqual(found.first?.area, .luuna, "a snapshot without the runtime area reports under Luuna")
        let separate = Holes.snapshot([.runtime]) { $0.runtimeHealth = .init(ok: false, detail: "degraded") }
        let candidates = SentinelDetectors.candidates(in: separate, tuning: SentinelTuning())
        XCTAssertEqual(candidates.map(\.detector), ["luuna.unhealthy"], "health alone, without tickets")
        XCTAssertEqual(candidates.first?.area, .runtime)
    }

    func testHubStaleNeedsATicketChangeAfterTheHub() {
        let hub = SentinelSnapshot.Project(
            id: "dw", title: "Daily Workspace", hubPath: "01-projects/dw/dw.md", hubModified: Holes.ago(days: 20))
        let moved = Holes.ticketRecord("DW-7", project: "dw", status: "open", updated: Holes.ago(days: 2))
        let elsewhere = Holes.ticketRecord("LU-7", project: "lu", status: "open", updated: Holes.ago(days: 2))
        let found = ProjectsHubStaleDetector().detect(
            Holes.snapshot([.projects]) {
                $0.projects = [hub]
                $0.tickets = [moved]
            }, tuning: SentinelTuning())
        let expected =
            "Hub note 01-projects/dw/dw.md has not changed for 20 days "
            + "while a ticket of Daily Workspace changed this week"
        XCTAssertEqual(found.first?.title, expected)
        let other = Holes.snapshot([.projects]) {
            $0.projects = [hub]
            $0.tickets = [elsewhere]
        }
        XCTAssertEqual(ProjectsHubStaleDetector().detect(other, tuning: SentinelTuning()), [])
    }

    func testLooseEndsSayPossibleLooseEndAndGroupByNote() {
        let text = [
            "- I’ll send the quarterly numbers to Dana",
            "- [ ] need to renew the domain",
            "- Follow up with Omar re lease",
        ]
        let note = SentinelSnapshot.DailyText(
            path: "Daily/2026-12-03.md", date: Holes.december(3, 0), text: text.joined(separator: "\n"))
        let snapshot = Holes.snapshot([.commitments]) { $0.recentDailyNotes = [note] }
        let found = CommitmentsLooseEndDetector().detect(snapshot, tuning: SentinelTuning())
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(
            found.first?.title,
            "Possible loose end in Daily/2026-12-03.md: “I’ll send the quarterly numbers to Dana” and 1 more")
        XCTAssertFalse(found.first?.title.lowercased().contains("task") ?? true)
        XCTAssertEqual(CommitmentsLooseEndDetector().detect(snapshot, tuning: strict), [], "2 × 3 = 6 days")
    }

    func testOverdueWaitsWholeDaysWhenTuned() {
        let snapshot = Holes.snapshot([.tasks]) {
            $0.loops = [.init(id: "task-1", source: .task, title: "File expenses", due: Holes.december(5, 17))]
        }
        let found = TasksOverdueDetector().detect(snapshot, tuning: SentinelTuning())
        XCTAssertEqual(found.first?.title, "Task “File expenses” was due 2026-12-05")
        XCTAssertEqual(found.first?.evidence, [SentinelEvidence(kind: .taskID, id: "task-1")])
        XCTAssertEqual(TasksOverdueDetector().detect(snapshot, tuning: strict), [], "due 2 days ago, needs 3")
    }

    func testUnreadRemindersStillCheckTasksAndKeepReminderFindings() {
        let snapshot = Holes.snapshot([.tasks]) {
            $0.loops = [.init(id: "task-1", source: .task, title: "File expenses", due: Holes.december(5, 17))]
        }
        let found = SentinelDetectors.candidates(in: snapshot, tuning: SentinelTuning())
        XCTAssertEqual(found.map(\.area), [.tasks])
        var ledger = SentinelLedger()
        let reminder = SentinelCandidate(
            detector: "tasks.overdue", area: .reminders, title: "Reminder “Call the bank” was due 2026-12-05",
            evidence: [SentinelEvidence(kind: .reminderID, id: "rem-1")], severity: .medium)
        ledger.merge([reminder], checkedAreas: [.tasks, .reminders], now: Holes.december(6, 9))
        ledger.merge(found, checkedAreas: [.tasks], now: Holes.december(7, 9))
        XCTAssertEqual(ledger.findings.first?.status, .open, "an unread Reminders source resolves nothing")
    }

    func testSessionsAndReviewsScaleWithTuning() {
        let snapshot = Holes.snapshot([.agentSessions, .reviewQueue]) {
            $0.sessions = [.init(id: "claude:1", title: "Claude Code in app", attentionSince: Holes.ago(hours: 3))]
            $0.pendingChanges = [.init(id: "c-1", path: "00-inbox/plan.md", proposedAt: Holes.ago(days: 3))]
        }
        let sessions = SessionsWaitingDetector().detect(snapshot, tuning: SentinelTuning())
        XCTAssertEqual(sessions.first?.title, "Claude Code in app has been waiting for you for 3 hours")
        let reviews = ReviewWaitingDetector().detect(snapshot, tuning: SentinelTuning())
        XCTAssertEqual(reviews.first?.title, "A change to 00-inbox/plan.md has waited for review for 3 days")
        XCTAssertEqual(SessionsWaitingDetector().detect(snapshot, tuning: strict), [])
        XCTAssertEqual(ReviewWaitingDetector().detect(snapshot, tuning: strict), [])
    }
}
