import DailyCore
import XCTest

@testable import DailyWorkspace

/// The presentation rules added by the 2026-11-26 UI improvements: Today's agenda against the clock, the count
/// tiles' destinations, "Needs you" by urgency, the project list's updated line and the Assistant's starters.
@MainActor
final class UIImprovementsTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func event(_ id: String, from start: TimeInterval, to end: TimeInterval, allDay: Bool = false)
        -> AgendaEvent
    {
        AgendaEvent(
            identifier: id, id: id, title: id, start: now.addingTimeInterval(start * 60),
            end: now.addingTimeInterval(end * 60), isAllDay: allDay, calendarID: "work", calendarTitle: "Work",
            color: .blue, location: nil)
    }

    // MARK: Agenda timing

    func testAgendaMarksPastNowAndOnlyTheEarliestUpcomingEventAsNext() {
        let events = [
            event("past", from: -120, to: -60),
            event("now", from: -10, to: 20),
            event("later", from: 90, to: 120),
            event("next", from: 25, to: 40),
            event("allDay", from: -600, to: 600, allDay: true),
        ]

        let timings = AgendaTiming.classify(events, now: now)

        XCTAssertEqual(timings["past"], .past)
        XCTAssertEqual(timings["now"], .now)
        XCTAssertEqual(timings["next"], .next(minutes: 25))
        XCTAssertNil(timings["later"], "Only one event is next")
        XCTAssertNil(timings["allDay"], "An all-day event is neither over nor next")
    }

    func testAgendaEventEndingNowIsPastAndNextRoundsUpToAWholeMinute() {
        let timings = AgendaTiming.classify(
            [event("ended", from: -30, to: 0), event("soon", from: 0.25, to: 30)], now: now)

        XCTAssertEqual(timings["ended"], .past)
        XCTAssertEqual(timings["soon"], .next(minutes: 1))
    }

    func testAgendaTimingWords() {
        XCTAssertNil(AgendaTiming.past.label, "A past event says it with quieter ink, not words")
        XCTAssertEqual(AgendaTiming.now.label, "Now")
        XCTAssertEqual(AgendaTiming.next(minutes: 25).label, "Next · in 25 min")
        XCTAssertEqual(AgendaTiming.next(minutes: 60).label, "Next · in 1 hr")
        XCTAssertEqual(AgendaTiming.next(minutes: 125).label, "Next · in 2 hr 5 min")
        XCTAssertEqual(AgendaTiming.next(minutes: 61).spoken, "next, in 1 hour 1 minute")
        XCTAssertEqual(AgendaTiming.now.spoken, "happening now")
    }

    // MARK: Today count tiles

    func testEveryCountTileOpensTheScreenThatListsIt() {
        let stats = TodayDue.stats(
            counts: OpenLoopCounts(open: 4, dueToday: 2, overdue: 1, bySource: [:]), needsYou: nil,
            needsYouGap: "Mail read capped at 100",
            events: nil)

        XCTAssertEqual(stats.map(\.destination), [.calendar, .openLoops, .openLoops, .openLoops])
        XCTAssertEqual(stats.last?.value, "—", "An inexact count still shows no number")
    }

    // MARK: Needs you by urgency

    private func task(_ id: String, due: LocalDay?, authority: LoopAuthority = .local) -> OpenLoop {
        let date = due.map { LoopDate(year: $0.year, month: $0.month, day: $0.day, raw: "\($0)") }
        return OpenLoop(
            authority: authority, nativeID: id, title: id, kind: "task", nativeStatus: "open", isDoneInSource: false,
            deadline: date, observedAt: now)
    }

    func testNeedsYouGroupsByTheOwnersOwnDatesInBucketOrder() {
        let today = LocalDay(year: 2026, month: 11, day: 26)
        let loops = [
            task("later", due: LocalDay(year: 2026, month: 11, day: 29)),
            OpenLoop(
                authority: .mail, nativeID: "invoice", title: "invoice", kind: "message",
                nativeStatus: MailOpenLoopReader.flaggedStatus, isDoneInSource: false, observedAt: now),
            task("undated", due: nil),
            task("dueToday", due: today, authority: .reminders),
            task("late", due: LocalDay(year: 2026, month: 11, day: 24)),
            task("alsoLate", due: LocalDay(year: 2026, month: 11, day: 20)),
        ]

        let groups = NeedsYouGroup.groups(loops, today: today)

        XCTAssertEqual(groups.map(\.bucket), [.overdue, .today, .upcoming, .noDate, .flaggedMail])
        XCTAssertEqual(groups.first?.loops.map(\.title), ["late", "alsoLate"], "Order inside a bucket is kept")
        XCTAssertEqual(groups.map(\.bucket.title), ["Overdue", "Today", "Upcoming", "No date", "Flagged mail"])
        XCTAssertEqual(groups.flatMap(\.loops).count, loops.count, "Every item lands in exactly one bucket")
    }

    func testEmptyBucketsAreLeftOut() {
        let groups = NeedsYouGroup.groups([task("undated", due: nil)], today: LocalDay(year: 2026, month: 11, day: 26))

        XCTAssertEqual(groups.map(\.bucket), [.noDate])
    }

    // MARK: Projects

    func testProjectListUpdatedLine() {
        XCTAssertNil(ProjectList.updated(modified: nil, now: now))
        XCTAssertEqual(ProjectList.updated(modified: now.addingTimeInterval(-60), now: now), "Updated today")
        let older = ProjectList.updated(modified: now.addingTimeInterval(-3 * 86_400), now: now)
        XCTAssertTrue(older?.hasPrefix("Updated ") == true)
        XCTAssertNotEqual(older, "Updated today")
    }

    // MARK: Assistant starters

    func testStartersNameTheMostRecentlyUpdatedProject() {
        let recent = AssistantSuggestions.mostRecent([
            (title: "Atlas", date: now.addingTimeInterval(-86_400)),
            (title: "Undated", date: nil),
            (title: "Daily Workspace", date: now),
        ])

        XCTAssertEqual(recent, "Daily Workspace")
        XCTAssertTrue(
            AssistantSuggestions.questions(recentProject: recent).contains("Where did I leave off on Daily Workspace?"))
        XCTAssertTrue(
            AssistantSuggestions.questions(recentProject: nil).contains("Which projects did I touch this week?"))
        XCTAssertNil(AssistantSuggestions.mostRecent([(title: "Undated", date: nil)]))
    }
}
