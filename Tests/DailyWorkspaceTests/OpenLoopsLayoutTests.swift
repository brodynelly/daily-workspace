import DailyCore
import XCTest

@testable import DailyWorkspace

/// The Open Loops list's sections, the unread-mail subject groups and the source strip's words.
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

    private func mail(_ id: String, _ subject: String, flagged: Bool = false) -> OpenLoop {
        loop(
            .mail, id, title: subject,
            status: flagged ? MailOpenLoopReader.flaggedStatus : MailOpenLoopReader.unreadStatus)
    }

    // MARK: Sections

    func testNeedsYouHoldsOpenTasksRemindersAndFlaggedMailAndUnreadMailIsSeparate() {
        let loops = [
            loop(.local, "task"),
            loop(.reminders, "reminder", status: "incomplete"),
            mail("flagged", "Invoice", flagged: true),
            mail("unread", "Newsletter"),
            loop(.local, "finished", status: "completed", done: true),
        ]

        let sections = OpenLoopsSections(loops)

        XCTAssertEqual(sections.needsYou.map(\.title), ["task", "reminder", "Invoice"])
        XCTAssertEqual(sections.unreadMail.flatMap(\.loops).map(\.title), ["Newsletter"])
        XCTAssertEqual(sections.unreadMailCount, 1)
        XCTAssertEqual(sections.done.map(\.title), ["finished"])
        XCTAssertTrue(sections.other.isEmpty)
        XCTAssertFalse(sections.isEmpty)
        XCTAssertTrue(OpenLoopsSections([]).isEmpty)
    }

    func testFlaggedMailFollowsTasksAndRemindersInNeedsYou() {
        let loops = [
            mail("flagged", "Alpha invoice", flagged: true),
            loop(.local, "Buy stamps"),
            loop(.reminders, "Call back", status: "incomplete"),
        ]

        XCTAssertEqual(OpenLoopsSections(loops).needsYou.map(\.title), ["Buy stamps", "Call back", "Alpha invoice"])
    }

    func testASubjectNeverDecidesTheSection() {
        // An unread message whose subject reads like a flag or a task is still unread mail.
        let sections = OpenLoopsSections([mail("m1", "[FLAGGED] Task overdue: action required")])

        XCTAssertTrue(sections.needsYou.isEmpty)
        XCTAssertEqual(sections.unreadMailCount, 1)
    }

    func testAMailStatusThatIsNeitherFlaggedNorUnreadIsNotCalledUnread() {
        let sections = OpenLoopsSections([loop(.mail, "m1", title: "Odd", status: "read status: false")])

        XCTAssertTrue(sections.unreadMail.isEmpty)
        XCTAssertEqual(sections.other.map(\.title), ["Odd"])
    }

    // MARK: Mail subject groups

    func testSubjectsGroupOnceTheirNumbersAreSetAside() {
        XCTAssertEqual(
            MailSubjectGroup.template(for: "[ATLAS] Issue ATLAS-103 status updated"), "[ATLAS] Issue … status updated")
        XCTAssertEqual(
            MailSubjectGroup.template(for: "Weekly digest #12: what changed"), "Weekly digest #…: what changed")
        XCTAssertEqual(MailSubjectGroup.template(for: "Re: Fwd: Plumber on 8:00 2026-11-12"), "Plumber on …")
        XCTAssertEqual(MailSubjectGroup.template(for: "[DW-7] Build (3/5) failed"), "[…] Build (…) failed")
        XCTAssertEqual(MailSubjectGroup.template(for: "Lunch?"), "Lunch?")
    }

    func testSingleMessagesComeFirstThenGroupsLargestFirstEachKeepingItsMessages() {
        let loops = [
            mail("a1", "[ATLAS] Issue ATLAS-1 status updated"),
            mail("d1", "Weekly digest #1: what changed"),
            mail("p1", "Plumber: confirming Thursday"),
            mail("a2", "[ATLAS] Issue ATLAS-2 status updated"),
            mail("d2", "weekly digest #2: what changed"),
            mail("a3", "[ATLAS] Issue ATLAS-3 status updated"),
        ]

        let groups = MailSubjectGroup.groups(loops)

        XCTAssertEqual(groups.map(\.loops.count), [1, 3, 2])
        XCTAssertEqual(groups[0].id, "mail:p1", "A lone message keeps its own id, so it is selected like any row")
        XCTAssertEqual(groups[0].title, "Plumber: confirming Thursday")
        XCTAssertEqual(groups[1].title, "[ATLAS] Issue … status updated")
        XCTAssertEqual(groups[1].loops.map(\.title).first, "[ATLAS] Issue ATLAS-1 status updated", "Verbatim subjects")
        XCTAssertTrue(groups[1].id.hasPrefix("subject:"))
        XCTAssertEqual(groups[2].loops.map(\.id), ["mail:d1", "mail:d2"], "Case does not split a group")
        XCTAssertEqual(Set(groups.map(\.id)).count, groups.count)
    }

    func testTheSnapshotsHeavyMailFoldsIntoAFewGroups() {
        let observation = MailOpenLoopReader(
            enabled: true,
            responseSource: FakeMailResponseSource(.data(rows: SnapshotMail.heavy, incomplete: true))
        ).readLoops(now: now)
        let sections = OpenLoopsSections(observation.value)

        XCTAssertTrue(MailOpenLoopReader.isCapped(observation))
        XCTAssertEqual(sections.needsYou.count, 5, "The invoice and four review requests within the first 100")
        XCTAssertEqual(sections.unreadMailCount, 95)
        XCTAssertEqual(sections.unreadMail.count, 5, "The plumber, three trackers and the weekly digest")
        XCTAssertEqual(sections.unreadMail.first?.title, "Plumber: confirming Thursday 8:00")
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
        XCTAssertNil(dated(.mail, 10, false).timing(today: today))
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
        reminders: PermissionStatus = .authorized, mailEnabled: Bool = true
    ) -> LoopSourceSummary {
        LoopSourceSummary(
            authority, observation: observation, reminders: reminders, mailEnabled: mailEnabled, now: now)
    }

    func testAReadSourceSaysWhatItHoldsWithoutGreen() {
        let local = summary(.local, observation(.populated, [loop(.local, "a"), loop(.local, "b")]))
        XCTAssertEqual(local.name, "Local tasks")
        XCTAssertEqual(local.state, "2 open")
        XCTAssertEqual(local.tone, .neutral)
        XCTAssertNil(local.fix)
        XCTAssertEqual(summary(.local, observation(.empty)).state, "Nothing open")

        let mailRead = summary(
            .mail, observation(.populated, [mail("1", "a", flagged: true), mail("2", "b"), mail("3", "c")]))
        XCTAssertEqual(mailRead.state, "1 flagged, 2 unread")
        XCTAssertEqual(summary(.mail, observation(.empty)).state, "Nothing flagged or unread")
        for item in [local, mailRead] { XCTAssertNotEqual(item.tone, .success) }

        let starred = OpenLoop(
            authority: .gmail, nativeID: "g1", title: "Invoice", kind: "message",
            nativeStatus: GmailOpenLoopReader.starredStatus, isDoneInSource: false, observedAt: now)
        XCTAssertEqual(summary(.gmail, observation(.populated, [starred])).state, "1 starred")
        let both = OpenLoop(
            authority: .gmail, nativeID: "g2", title: "Lunch", kind: "message",
            nativeStatus: GmailOpenLoopReader.starredUnreadStatus, isDoneInSource: false, observedAt: now)
        XCTAssertEqual(summary(.gmail, observation(.populated, [both])).state, "1 starred, 1 unread")
    }

    func testASourceThatIsNotConnectedSaysSoAndOffersItsOneFix() {
        let notAllowed = summary(.reminders, nil, reminders: .notRequested)
        XCTAssertEqual(notAllowed.state, "Not allowed")
        XCTAssertEqual(notAllowed.tone, .attention)
        XCTAssertEqual(notAllowed.fix, .allowReminders)
        XCTAssertEqual(summary(.reminders, nil, reminders: .denied).fix, .openRemindersPrivacy)
        XCTAssertNil(summary(.reminders, nil, reminders: .restricted).fix)
        XCTAssertEqual(summary(.reminders, nil, reminders: .unavailable).tone, .interrupted)

        let off = summary(.mail, observation(.unauthorized), mailEnabled: false)
        XCTAssertEqual(off.state, "Off")
        XCTAssertEqual(off.fix, .openMailSettings)
        let denied = summary(.mail, observation(.unauthorized))
        XCTAssertEqual(denied.state, "Not allowed")
        XCTAssertEqual(denied.fix, .openAutomationPrivacy)

        for item in [notAllowed, off, denied] {
            XCTAssertFalse(item.state.contains("Nothing"), "An inaccessible source is never nothing to do")
        }
    }

    func testAnUnreadOrFailedSourceIsNeverNothingOpen() {
        XCTAssertEqual(summary(.local, nil).state, "Not read yet")
        XCTAssertEqual(
            LoopSourceSummary(.mail, observation: nil, reminders: .authorized, mailEnabled: true, isRefreshing: true)
                .state,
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

    func testACappedMailReadSaysOneHundredPlusAndCappedNeverABareCount() {
        let loops = (1...MailOpenLoopReader.maximumRows).map { mail("\($0)", "Subject \($0)") }
        let capped = summary(.mail, observation(.partial(issues: [MailOpenLoopReader.cappedIssue]), loops))

        XCTAssertEqual(capped.state, "100+ messages, capped")
        XCTAssertEqual(capped.tone, .attention)
        XCTAssertTrue(capped.detail.contains("Mail stopped at 100 messages"), capped.detail)

        let invalid = summary(
            .mail,
            observation(
                .partial(issues: [SourceIssue(message: "Mail returned invalid message metadata.")]),
                [
                    mail("1", "a")
                ]))
        XCTAssertEqual(invalid.state, "1 message, some unreadable")
    }

    func testACappedMailReadLeavesTheOpenLoopsBadgeAndTheStripSaysWhy() async {
        let rows = (1...MailOpenLoopReader.maximumRows).map {
            ["<m\($0)@mail.example>", "Subject \($0)", MailOpenLoopReader.appleScriptFlagged]
        }
        let mail = FakeMailResponseSource(.data(rows: rows, incomplete: true))
        let reminders = FakeReminderStore()
        reminders.authorization = .notRequested
        let store = OpenLoopsStore(
            tasks: TaskStore(makePersistence: { InMemoryTaskPersistence() }),
            reminders: RemindersService(store: reminders), mailEnabled: true,
            makeMail: { MailOpenLoopReader(enabled: $0, responseSource: mail) })

        await store.refresh()

        XCTAssertTrue(MailOpenLoopReader.isCapped(store.observations[.mail]))
        XCTAssertEqual(store.needsYouCount, 0, "Mail is on its own screen; Open Loops counts local tasks")
        let strip = LoopSourceSummary(
            .mail, observation: store.observations[.mail], reminders: .notRequested, mailEnabled: true)
        XCTAssertEqual(strip.state, "100+ messages, capped")
    }

    // MARK: Filter

    func testTheFilterOffersOnlyTheSourcesThisScreenListsAndSaysWhatItHides() {
        XCTAssertEqual(LoopSourceFilter.offered, [.all, .local, .reminders, .mail, .gmail])
        XCTAssertTrue(OpenLoopsFilter().isDefault)
        XCTAssertNil(OpenLoopsFilter().summary)
        XCTAssertEqual(OpenLoopsFilter(source: .mail).summary, "Mail")
        XCTAssertEqual(
            OpenLoopsFilter(source: .local, project: "alpha", showDone: true).summary,
            "Local, project:alpha, done items included")
    }
}
