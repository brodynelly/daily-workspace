import DailyCore
import XCTest

@testable import DailyWorkspace

@MainActor
final class TaskStoreTests: XCTestCase {
    func testAddThatCannotBeSavedIsRolledBackAndReported() {
        let persistence = InMemoryTaskPersistence()
        persistence.failSaves = true
        let store = TaskStore(makePersistence: { persistence })

        XCTAssertFalse(store.add(title: "Call Sam", due: nil))

        XCTAssertTrue(store.tasks.items.isEmpty)
        XCTAssertEqual(store.message, "Tasks could not be saved: disk full")
    }

    func testAFailedEditKeepsTheSheetFieldsAndTheReasonUntilItSaves() throws {
        let persistence = InMemoryTaskPersistence()
        let store = TaskStore(makePersistence: { persistence })
        store.add(title: "Pay rent", due: nil)
        let task = try XCTUnwrap(store.tasks.items.first)
        var form = TaskEditForm(task)
        form.title = "Pay rent and water plants"
        form.hasDue = true
        form.link = "01-projects/home.md"
        persistence.failSaves = true

        XCTAssertFalse(form.save(task.id, to: store), "The sheet stays open")
        XCTAssertEqual(form.title, "Pay rent and water plants")
        XCTAssertTrue(form.hasDue)
        XCTAssertEqual(form.link, "01-projects/home.md")
        XCTAssertEqual(form.error, "Tasks could not be saved: disk full")
        XCTAssertEqual(store.tasks.items.map(\.title), ["Pay rent"])

        persistence.failSaves = false
        XCTAssertTrue(form.save(task.id, to: store), "The sheet closes once the edit is on disk")
        XCTAssertNil(form.error)
        let saved = try XCTUnwrap(persistence.stored.items.first)
        XCTAssertEqual(saved.title, "Pay rent and water plants")
        XCTAssertEqual(saved.noteLink, "01-projects/home.md")
        XCTAssertNotNil(saved.due)
    }

    func testSavingATaskDeletedWhileTheSheetWasOpenKeepsTheSheetAndSaysWhy() throws {
        let persistence = InMemoryTaskPersistence()
        let store = TaskStore(makePersistence: { persistence })
        store.add(title: "Pay rent", due: nil)
        let task = try XCTUnwrap(store.tasks.items.first)
        var form = TaskEditForm(task)
        form.title = "Pay rent today"
        store.delete(task)
        let saves = persistence.saveCount

        XCTAssertFalse(form.save(task.id, to: store), "The sheet stays open")
        XCTAssertEqual(form.error, "This task no longer exists.")
        XCTAssertEqual(form.title, "Pay rent today")
        XCTAssertEqual(persistence.saveCount, saves)
        XCTAssertTrue(persistence.stored.items.isEmpty)
    }

    func testUndoDeletePersistsTheRestoredTask() throws {
        let persistence = InMemoryTaskPersistence()
        let store = TaskStore(makePersistence: { persistence })
        store.add(title: "Water plants", due: nil)
        let task = try XCTUnwrap(store.tasks.items.first)

        store.delete(task)
        XCTAssertTrue(persistence.stored.items.isEmpty)
        store.undoDelete()

        XCTAssertEqual(persistence.stored.items.map(\.id), [task.id])
        XCTAssertNil(store.recentlyDeleted)
    }

    func testUnavailableStorageRefusesAddsAndSaysWhy() {
        let store = TaskStore(makePersistence: { throw TestFailure("no Application Support") })
        XCTAssertEqual(store.message, "Tasks could not be loaded: no Application Support")

        XCTAssertFalse(store.add(title: "Lost on quit", due: nil))

        XCTAssertTrue(store.tasks.items.isEmpty)
        XCTAssertEqual(store.message, "Tasks are not being saved: storage is unavailable.")
    }

    func testUnreadableTasksFileIsNeverOverwritten() {
        let persistence = InMemoryTaskPersistence()
        persistence.failLoads = true
        let store = TaskStore(makePersistence: { persistence })
        XCTAssertNotNil(store.loadError)

        XCTAssertFalse(store.add(title: "Would replace the file", due: nil))

        XCTAssertEqual(persistence.saveCount, 0)
    }

    func testToggleThatCannotBeSavedIsRolledBack() throws {
        let persistence = InMemoryTaskPersistence()
        let store = TaskStore(makePersistence: { persistence })
        store.add(title: "Pay rent", due: nil)
        let task = try XCTUnwrap(store.tasks.items.first)
        persistence.failSaves = true

        store.toggle(task)

        XCTAssertFalse(try XCTUnwrap(store.tasks.items.first).isCompleted)
        XCTAssertEqual(store.message, "Tasks could not be saved: disk full")
    }

    func testDeleteThatCannotBeSavedKeepsTheTaskAndOffersNoUndo() throws {
        let persistence = InMemoryTaskPersistence()
        let store = TaskStore(makePersistence: { persistence })
        store.add(title: "Pay rent", due: nil)
        let task = try XCTUnwrap(store.tasks.items.first)
        persistence.failSaves = true

        store.delete(task)

        XCTAssertEqual(store.tasks.items.map(\.id), [task.id])
        XCTAssertNil(store.recentlyDeleted)
    }
}
