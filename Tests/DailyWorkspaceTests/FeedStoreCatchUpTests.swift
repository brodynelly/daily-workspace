import DailyCore
import XCTest

@testable import DailyWorkspace

/// Feed's catch-up counts overdue loops per source from `OpenLoopsStore`, and each item opens the screen that lists
/// that source, so an overdue reminder never sends the person to the local-only Open Loops screen.
@MainActor
final class FeedStoreCatchUpTests: XCTestCase {
    func testOverdueTasksAndRemindersAreCountedApartAndOpenTheirOwnScreens() async throws {
        let calendar = Calendar.current
        let due = LocalDay(year: 2026, month: 11, day: 12)
        let nextDay = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 13, hour: 12)))
        let persistence = InMemoryTaskPersistence()
        persistence.stored.add(title: "Pay rent", due: due)
        persistence.stored.add(title: "Renew passport", due: due)
        let reminderStore = FakeReminderStore()
        reminderStore.reminders = [
            ReminderEntry(
                id: "rem-1", title: "Dentist", list: "Personal",
                due: calendar.date(from: DateComponents(year: 2026, month: 11, day: 12, hour: 9)))
        ]
        let store = OpenLoopsStore(
            tasks: TaskStore(makePersistence: { persistence }), reminders: RemindersService(store: reminderStore),
            makeMail: { MailOpenLoopReader(enabled: $0, responseSource: FakeMailResponseSource(.unsupported)) },
            now: { nextDay })
        await store.refresh()

        let counts = store.counts
        XCTAssertEqual(counts.overdueBySource, [.local: 2, .reminders: 1])
        let items = FeedCatchUp.items(projects: [], pendingReviews: 0, overdue: counts.overdueBySource, now: nextDay)

        XCTAssertEqual(items.map(\.id), ["overdue:local", "overdue:reminders"])
        XCTAssertEqual(items.map(\.title), ["2 tasks are overdue", "1 reminder is overdue"])
        XCTAssertEqual(items.map(\.action), [.go(.openLoops), .go(.reminders)])
        XCTAssertEqual(items.map(\.source), ["Open Loops", "Reminders"])
        for (item, source) in zip(items, [LoopAuthority.local, .reminders]) {
            guard case .go(let screen) = item.action else { return XCTFail("\(item.id) opens no screen") }
            XCTAssertEqual(screen.loopAuthorities, [source], "\(item.id) opens the screen that lists it")
        }
    }
}
