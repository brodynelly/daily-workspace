import DailyCore
import XCTest

@testable import DailyWorkspace

/// Today's projections of Open Loops, its stat tiles, its note panel and its inline capture.
@MainActor
final class TodayScreenTests: XCTestCase {
    private let today = LoopVaultFixture.today

    private func makeStore() async throws -> OpenLoopsStore {
        let persistence = InMemoryTaskPersistence()
        persistence.stored.add(title: "Pay rent", due: today)
        persistence.stored.add(title: "Return books", due: LocalDay(year: 2026, month: 11, day: 9))
        persistence.stored.add(title: "Someday", due: nil)
        let done = try XCTUnwrap(persistence.stored.add(title: "Filed taxes", due: today))
        persistence.stored.complete(id: done.id)
        let tasks = TaskStore(makePersistence: { persistence })
        let reminders = RemindersService(store: FakeReminderStore())
        let store = OpenLoopsStore(tasks: tasks, reminders: reminders, vaultRoot: nil)
        await store.refresh()
        return store
    }

    func testDueTodayListsOverdueFirstThenLocalItems() async throws {
        let store = try await makeStore()

        let items = TodayDue.items(from: store, on: today)

        XCTAssertEqual(
            items.map(\.loop.title),
            ["Return books", "Pay rent", "Filed taxes"])
        XCTAssertEqual(items.filter(\.isOverdue).map(\.loop.title), ["Return books"])
        XCTAssertFalse(items.contains { $0.loop.title == "Someday" })
        XCTAssertTrue(items.allSatisfy { $0.loop.authority == .local })
    }

    func testDueTodayDropsUndatedAndLuunaAndMailEvenWhenHandedThem() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let date = LoopDate(year: 2026, month: 11, day: 12, raw: "2026-11-12")
        let run = OpenLoop(
            authority: .luuna, nativeID: "run-1", title: "Completed run", kind: "run",
            nativeStatus: "completed", isDoneInSource: true, scheduled: date, observedAt: now)
        let mail = OpenLoop(
            authority: .mail, nativeID: "message-1", title: "Unread message", kind: "message",
            nativeStatus: "unread", isDoneInSource: false, deadline: date, observedAt: now)
        let undated = OpenLoop(
            authority: .local, nativeID: "x", title: "Undated", kind: "task", nativeStatus: "open",
            isDoneInSource: false, observedAt: now)

        XCTAssertTrue(TodayDue.items(dueToday: [run, mail, undated], overdue: [run, mail], on: today).isEmpty)
    }

    func testOpenAndDoneStatusesAreQuietAndTimingCarriesOverdueNeverSuccess() async throws {
        let store = try await makeStore()
        let items = TodayDue.items(from: store, on: today)
        let tones = Dictionary(uniqueKeysWithValues: items.map { ($0.loop.title, TodayDue.tone(for: $0.loop)) })

        XCTAssertEqual(tones["Pay rent"], .neutral, "An ordinary open task does not shout")
        XCTAssertEqual(tones["Filed taxes"], .neutral)
        XCTAssertFalse(tones.values.contains(.success))
        let overdue = try XCTUnwrap(items.first { $0.isOverdue })
        XCTAssertEqual(TodayDue.meta(overdue, on: today).timing, LoopTiming.overdue)
        XCTAssertEqual(LoopTiming.tone(LoopTiming.overdue), .danger)
    }

    func testStatTilesComeFromOpenLoopCountsAndTheBadgeCount() async throws {
        let store = try await makeStore()
        let counts = store.counts(on: today)
        let items = TodayDue.items(from: store, on: today)

        let stats = TodayDue.stats(from: store, on: today, events: 3)

        XCTAssertEqual(stats.map(\.term), ["Events today", "Due today", "Overdue", "Needs you"])
        let needsYou = try XCTUnwrap(store.needsYouCount, "Local tasks read, Reminders not allowed, Mail off")
        XCTAssertEqual(
            stats.map(\.value), ["3", counts.dueToday.formatted(), counts.overdue.formatted(), needsYou.formatted()])
        XCTAssertEqual(counts.dueToday, items.filter { !$0.isOverdue && !$0.loop.isDoneInSource }.count)
        XCTAssertEqual(counts.overdue, items.filter(\.isOverdue).count)
        let unreadable = TodayDue.stats(from: store, on: today, events: nil)[0]
        XCTAssertEqual(unreadable.value, "—", "No calendar access is not an empty day")
        XCTAssertNotNil(unreadable.comparison)
    }

    /// Today's "Needs you" is the sidebar badge's number (`WorkspaceSidebar` shows `needsYouCount`), and "—" with
    /// the reason whenever the badge is hidden because the count cannot be exact.
    func testNeedsYouMatchesTheSidebarBadgeInTheSnapshotFixtures() throws {
        let fixtures: [(String, SnapshotOptions)] = [
            ("populated", SnapshotOptions()),
            ("mailHeavy", SnapshotOptions(mailRows: SnapshotMail.heavy, mailIncomplete: true)),
            ("mailCouple", SnapshotOptions(mailRows: SnapshotMail.couple)),
        ]
        for (name, options) in fixtures {
            let workspace = try SnapshotWorkspace(options: options, testCase: self)
            let store = workspace.model.openLoops
            let tile = try XCTUnwrap(
                TodayDue.stats(from: store, on: workspace.today, events: nil).last, name)
            XCTAssertEqual(tile.term, "Needs you", name)
            XCTAssertEqual(tile.value, store.needsYouCount.map { $0.formatted() } ?? "—", name)
            XCTAssertEqual(tile.comparison, store.needsYouGap, name)
        }
        let heavy = try SnapshotWorkspace(
            options: SnapshotOptions(mailRows: SnapshotMail.heavy, mailIncomplete: true), testCase: self)
        XCTAssertNil(heavy.model.openLoops.needsYouCount, "A capped read hides the badge")
        XCTAssertEqual(heavy.model.openLoops.needsYouGap, "Mail read capped at 100")
    }

    func testTodayNoteLocationRefusesWithoutAFolderAndReportsExistence() throws {
        let root = try makeTemporaryVault(self)
        let model = AppModel(dependencies: .test())
        model.useVault(at: root)
        guard case .refused(let reason) = TodayNoteLocation.current(in: model) else {
            return XCTFail("Expected a refusal without a daily-note folder")
        }
        XCTAssertFalse(reason.isEmpty)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), [], "Nothing was written")

        try write(
            #"{"folder": "daily", "format": "YYYY-MM-DD"}"#,
            to: root.appendingPathComponent(".obsidian/daily-notes.json"))
        let path = "daily/\(LocalDay(Date())).md"
        XCTAssertEqual(TodayNoteLocation.current(in: model), .resolved(path: path, exists: false))
        model.openToday(create: true)
        XCTAssertEqual(TodayNoteLocation.current(in: model), .resolved(path: path, exists: true))
    }

    func testNotePreviewIsTheFirstTwelveLines() {
        let text = (1...20).map { "line \($0)" }.joined(separator: "\n") + "\n\n"
        let preview = TodayNotePreview(text: text)
        XCTAssertEqual(preview.lines.count, 12)
        XCTAssertEqual(preview.lines.last, "line 12")
        XCTAssertTrue(preview.isTruncated)
        XCTAssertFalse(TodayNotePreview(text: "# Today\n\n- one\n\n").isTruncated)
        XCTAssertEqual(TodayNotePreview(text: "# Today\n\n- one\n\n").lines, ["# Today", "", "- one"])
    }

    func testPreviewSkipsOnlyClosedFrontmatter() {
        XCTAssertEqual(TodayNotePreview(text: "---\r\ntype: daily\r\n---\r\n\r\n# Today").lines, ["# Today"])
        XCTAssertEqual(TodayNotePreview(text: "---\ntype: daily").lines, ["---", "type: daily"])
    }

    func testCaptureKeepsTheDraftOnFailureAndSaysCapturedOnlyAfterASave() {
        let persistence = InMemoryTaskPersistence()
        persistence.failSaves = true
        let model = AppModel(dependencies: .test(tasks: persistence))
        var state = TodayCaptureState()
        state.draft = "Buy milk"

        XCTAssertFalse(state.apply(model.capture(state.draft, to: state.destination)))
        XCTAssertEqual(state.draft, "Buy milk")
        XCTAssertEqual(state.status, .failed("Tasks could not be saved: disk full"))

        persistence.failSaves = false
        XCTAssertTrue(state.apply(model.capture(state.draft, to: state.destination)))
        XCTAssertEqual(state.draft, "")
        XCTAssertEqual(state.status, .captured(.task))
        XCTAssertEqual(model.tasks.tasks.items.map(\.title), ["Buy milk"])

        state.edited()
        XCTAssertEqual(state.status, .captured(.task), "Clearing the field after a save keeps the confirmation")
        state.draft = "Next"
        state.edited()
        XCTAssertNil(state.status)
    }

    func testDueRowsReadAsOpenLoopsRowsDateThenTiming() async throws {
        let store = try await makeStore()
        let items = TodayDue.items(from: store, on: today)
        let overdue = try XCTUnwrap(items.first { $0.isOverdue })
        let current = try XCTUnwrap(items.first { !$0.isOverdue && !$0.loop.isDoneInSource })

        let overdueMeta = TodayDue.meta(overdue, on: today)
        XCTAssertEqual(overdueMeta.dates, overdue.loop.dateWords(today: today), "The same date line as Open Loops")
        XCTAssertTrue(overdueMeta.dates.first?.hasPrefix("Due ") == true, "\(overdueMeta.dates)")
        XCTAssertEqual(overdueMeta.timing, LoopTiming.overdue)
        XCTAssertEqual(TodayDue.meta(current, on: today).timing, LoopTiming.today)
        XCTAssertEqual(TodayDue.sourceName(overdue.loop.authority), "Local")
    }

    func testSummaryCountsSayWhyACountIsMissing() {
        let counts = TodayDue.stats(
            counts: OpenLoopCounts(open: 5, dueToday: 2, overdue: 1, bySource: [:]), needsYou: nil,
            needsYouGap: "Mail read capped at 100", events: nil)
        XCTAssertEqual(TodaySummary.spoken(counts[1]), "Due today, 2")
        XCTAssertEqual(TodaySummary.spoken(counts[0]), "Events today, not available: Calendar not connected")
        XCTAssertEqual(TodaySummary.spoken(counts[3]), "Needs you, not available: Mail read capped at 100")
    }

    func testAgendaAndDueSitSideBySideOnlyWhenBothFit() throws {
        XCTAssertNil(TodayColumns.widths(TodayColumns.minimumSideBySide - 1))
        let (left, right) = try XCTUnwrap(TodayColumns.widths(1080))
        XCTAssertEqual(left + right + TodayColumns.gap, 1080)
        XCTAssertEqual(left, right)
    }

    func testNotePreviewRendersMarkdownLinesWithoutReadingCheckboxesAsTasks() {
        let lines = [
            "# 2026-11-26", "", "", "## Plan", "- Land the harness", "  - Nested step", "- [ ] Old box",
            "- [x] Done box", "1. First", "> Quoted", "Plain **bold** line",
        ]
        XCTAssertEqual(
            TodayNoteBlock.blocks(lines),
            [
                .heading(level: 1, text: "2026-11-26"), .blank, .heading(level: 2, text: "Plan"),
                .item(depth: 0, marker: .bullet, text: "Land the harness"),
                .item(depth: 1, marker: .bullet, text: "Nested step"),
                .item(depth: 0, marker: .checkbox(checked: false), text: "Old box"),
                .item(depth: 0, marker: .checkbox(checked: true), text: "Done box"),
                .item(depth: 0, marker: .number("1."), text: "First"), .quote("Quoted"),
                .paragraph("Plain **bold** line"),
            ])
        XCTAssertEqual(TodayNoteBlock.parse("#hashtag"), .paragraph("#hashtag"), "A tag is not a heading")
    }

    func testNotePreviewKeepsOnlyWebLinksActionableAsProjectsDoes() {
        let line = "See [plan](https://example.com/plan), [secret](file:///tmp/private) and [app](obsidian://open?x=1)"
        let rendered = TodayNoteRendered.attributed(line)
        XCTAssertEqual(String(rendered.characters), "See plan, secret and app")
        XCTAssertEqual(rendered.runs.compactMap { $0.link?.absoluteString }, ["https://example.com/plan"])
        XCTAssertEqual(rendered, ProjectDetailCard.renderMarkdown(line), "Note prose reads the same on both screens")
    }

    func testCaptureOffersOneDestinationPickerWithSentenceCaseItems() {
        XCTAssertEqual(AppModel.CaptureDestination.pickerLabel, "Save to")
        XCTAssertEqual(
            AppModel.CaptureDestination.allCases.map(\.menuTitle),
            ["Task for today", "Today's note", "Quick Notes", "Inbox note"])
        XCTAssertEqual(AppModel.CaptureDestination.task.fieldPrompt, "What needs doing?")
    }

    func testVaultDestinationsRequireReviewWithoutClearingDraft() {
        var state = TodayCaptureState()
        state.draft = "Keep this thought"

        for destination in [AppModel.CaptureDestination.quickNotes, .inbox] {
            state.destination = destination
            XCTAssertTrue(state.requiresVaultReview)
            XCTAssertEqual(state.draft, "Keep this thought")
            XCTAssertNil(state.status)
        }

        for destination in [AppModel.CaptureDestination.task, .note] {
            state.destination = destination
            XCTAssertFalse(state.requiresVaultReview)
        }
    }

}
