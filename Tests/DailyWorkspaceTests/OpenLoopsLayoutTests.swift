import DailyCore
import XCTest

@testable import DailyWorkspace

/// The Open Loops list's sections and the source strip's words.
@MainActor
final class OpenLoopsLayoutTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func loop(
        _ authority: LoopAuthority, _ id: String, title: String? = nil, status: String = "open", done: Bool = false
    ) -> OpenLoop {
        OpenLoop(
            authority: authority, nativeID: id, title: title ?? id, kind: "task", nativeStatus: status,
            isDoneInSource: done, observedAt: now)
    }

    // MARK: Sections

    func testNeedsYouHoldsOpenTasksAndRemindersAndDoneIsSeparate() {
        let loops = [
            loop(.local, "task"),
            loop(.reminders, "reminder", status: "incomplete"),
            loop(.local, "finished", status: "completed", done: true),
        ]

        let sections = OpenLoopsSections(loops)

        XCTAssertEqual(sections.needsYou.map(\.title), ["task", "reminder"])
        XCTAssertEqual(sections.done.map(\.title), ["finished"])
        XCTAssertTrue(sections.other.isEmpty)
        XCTAssertFalse(sections.isEmpty)
        XCTAssertTrue(OpenLoopsSections([]).isEmpty)
    }

    // MARK: Timing

    func testTimingComesFromTheOwnersOwnDatesOnly() {
        let today = LocalDay(year: 2026, month: 11, day: 12)
        let dated = { (authority: LoopAuthority, day: Int, done: Bool) in
            OpenLoop(
                authority: authority, nativeID: "\(authority)-\(day)", title: "t", kind: "task", nativeStatus: "open",
                isDoneInSource: done, deadline: LoopDate(year: 2026, month: 11, day: day, raw: "2026-11-\(day)"),
                observedAt: self.now)
        }
        XCTAssertEqual(dated(.local, 12, false).timing(today: today), "today")
        XCTAssertEqual(dated(.reminders, 10, false).timing(today: today), "overdue")
        XCTAssertNil(dated(.local, 14, false).timing(today: today))
        XCTAssertNil(dated(.local, 10, true).timing(today: today), "Done items are never overdue")
        XCTAssertNil(dated(.luuna, 10, false).timing(today: today))
        XCTAssertNil(loop(.local, "undated").timing(today: today))
    }

    // MARK: Source strip

    func testMultipleUnreadableSourcesNeverClaimNothingOpen() {
        XCTAssertEqual(OpenLoopsView.unreadableEmptyTitle(unreadSourceCount: 2, sourceCount: 2), "Sources not read")
        XCTAssertEqual(
            OpenLoopsView.unreadableEmptyTitle(unreadSourceCount: 1, sourceCount: 2),
            "No items from sources that were read")
    }

    private func observation(
        _ state: SourceState, _ loops: [OpenLoop] = [], lastSuccess: Date? = nil
    ) -> SourceObservation<[OpenLoop]> {
        SourceObservation(state: state, value: loops, observedAt: now, lastSuccessAt: lastSuccess)
    }

    private func summary(
        _ authority: LoopAuthority, _ observation: SourceObservation<[OpenLoop]>?,
        reminders: PermissionStatus = .authorized
    ) -> LoopSourceSummary {
        LoopSourceSummary(authority, observation: observation, reminders: reminders, now: now)
    }

    func testAReadSourceSaysWhatItHoldsWithoutGreen() {
        let local = summary(.local, observation(.populated, [loop(.local, "a"), loop(.local, "b")]))
        XCTAssertEqual(local.name, "Local tasks")
        XCTAssertEqual(local.state, "2 open")
        XCTAssertEqual(local.tone, .neutral)
        XCTAssertNil(local.fix)
        XCTAssertEqual(summary(.local, observation(.empty)).state, "Nothing open")

        XCTAssertNotEqual(local.tone, .success)
    }

    func testASourceThatIsNotConnectedSaysSoAndOffersItsOneFix() {
        let notAllowed = summary(.reminders, nil, reminders: .notRequested)
        XCTAssertEqual(notAllowed.state, "Not allowed")
        XCTAssertEqual(notAllowed.tone, .attention)
        XCTAssertEqual(notAllowed.fix, .allowReminders)
        XCTAssertEqual(summary(.reminders, nil, reminders: .denied).fix, .openRemindersPrivacy)
        XCTAssertNil(summary(.reminders, nil, reminders: .restricted).fix)
        XCTAssertEqual(summary(.reminders, nil, reminders: .unavailable).tone, .interrupted)

        let denied = summary(.reminders, nil, reminders: .denied)
        for item in [notAllowed, denied] {
            XCTAssertFalse(item.state.contains("Nothing"), "An inaccessible source is never nothing to do")
        }
    }

    func testAnUnreadOrFailedSourceIsNeverNothingOpen() {
        XCTAssertEqual(summary(.local, nil).state, "Not read yet")
        XCTAssertEqual(
            LoopSourceSummary(.local, observation: nil, reminders: .authorized, isRefreshing: true).state,
            "Reading…")
        let failed = summary(.local, observation(.unavailable(reason: "tasks.json could not be read.")))
        XCTAssertEqual(failed.state, "Unavailable")
        XCTAssertEqual(failed.tone, .interrupted)
        XCTAssertTrue(failed.detail.contains("tasks.json could not be read."))

        let earlier = now.addingTimeInterval(-600)
        let stale = summary(.local, observation(.unavailable(reason: "gone."), lastSuccess: earlier))
        XCTAssertTrue(stale.state.hasPrefix("Unavailable · last read "), stale.state)
        XCTAssertTrue(stale.detail.contains("Showing the last read"), stale.detail)
    }

    func testAPartialReadSaysSomeItemsAreUnreadable() {
        let issue = SourceIssue(message: "One row was unreadable.")
        let partial = summary(.local, observation(.partial(issues: [issue]), [loop(.local, "a")]))
        XCTAssertEqual(partial.state, "1 open, some unreadable")
        XCTAssertEqual(partial.tone, .attention)
    }

    // MARK: Filter

    func testTheFilterOffersOnlyTheSourcesThisScreenListsAndSaysWhatItHides() {
        XCTAssertEqual(LoopSourceFilter.offered, [.all, .local, .reminders])
        XCTAssertTrue(OpenLoopsFilter().isDefault)
        XCTAssertNil(OpenLoopsFilter().summary)
        XCTAssertEqual(OpenLoopsFilter(source: .reminders).summary, "Reminders")
        XCTAssertEqual(
            OpenLoopsFilter(source: .local, project: "alpha", showDone: true).summary,
            "Local, project:alpha, done items included")
    }
}
