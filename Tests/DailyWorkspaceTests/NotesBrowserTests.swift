import DailyCore
import XCTest

@testable import DailyWorkspace

/// The note browser's choices: a click opens a note, the arrow keys only move the highlight, and today's note is
/// created only by the explicit primary action, never by a selection.
@MainActor
final class NotesBrowserTests: XCTestCase {
    private var root: URL!
    private var model: AppModel!
    private var todayPath: String!

    override func setUp() async throws {
        root = try makeTemporaryVault(self)
        model = AppModel(
            dependencies: .test {
                $0.dailyNoteSource = .custom
                $0.dailyFolder = "Daily"
            })
        todayPath = try DailyNoteTemplate(folder: "Daily").relativePath(for: Date())
        model.useVault(at: root)
        XCTAssertNotNil(model.vaultSession.vault, "\(model.vaultSession.state)")
    }

    private var todayFile: URL { root.appendingPathComponent(todayPath) }

    func testSelectingTheTodayRowForAMissingNoteWritesNoFile() {
        let today = NoteBrowserItem(section: .today, path: todayPath)
        XCTAssertEqual(today.action(.select, todayExists: false), .highlight, "a click does not create it")
        XCTAssertEqual(today.action(.browse, todayExists: false), .highlight, "nor do the arrow keys")

        for gesture in [NoteBrowserItem.Gesture.select, .browse] {
            today.action(gesture, todayExists: false).perform(on: model)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: todayFile.path), "no daily note was written")
        XCTAssertNil(model.document.url)
    }

    func testOnlyThePrimaryActionCreatesTodaysNote() {
        let today = NoteBrowserItem(section: .today, path: todayPath)
        XCTAssertEqual(today.action(.primary, todayExists: false), .openToday(create: true))
        today.action(.primary, todayExists: false).perform(on: model)
        XCTAssertTrue(FileManager.default.fileExists(atPath: todayFile.path))
        XCTAssertEqual(model.document.relativePath, todayPath)
    }

    func testAClickOpensAnExistingTodayNoteWithoutCreating() {
        let today = NoteBrowserItem(section: .today, path: todayPath)
        XCTAssertEqual(today.action(.select, todayExists: true), .openToday(create: false))
    }

    func testArrowingThroughRecentKeepsItsOrderAndOpensNothing() throws {
        for name in ["a", "b", "c"] { try write("\(name)\n", to: root.appendingPathComponent("notes/\(name).md")) }
        for name in ["c", "b", "a"] { model.openNote("notes/\(name).md") }
        let recents = model.preferences.recentNotes
        XCTAssertEqual(recents, ["notes/a.md", "notes/b.md", "notes/c.md"])

        for path in recents {
            let item = NoteBrowserItem(section: .recent, path: path)
            XCTAssertEqual(item.action(.browse, todayExists: true), .highlight)
            item.action(.browse, todayExists: true).perform(on: model)
        }
        XCTAssertEqual(model.preferences.recentNotes, recents, "Recent keeps its order while browsing")
        XCTAssertEqual(model.document.relativePath, "notes/a.md", "the open note did not change")

        let third = NoteBrowserItem(section: .recent, path: "notes/c.md")
        XCTAssertEqual(third.action(.primary, todayExists: true), .open(path: "notes/c.md"))
        XCTAssertEqual(third.action(.select, todayExists: true), .open(path: "notes/c.md"), "a click opens")
    }

    func testIncompleteSearchNeverReadsAsEmpty() {
        XCTAssertEqual(
            SearchResultsSection.status(notes: 0, results: 0, query: "", skipped: 0)?.text,
            "The vault has no Markdown notes to search.")
        XCTAssertEqual(
            SearchResultsSection.status(notes: 4, results: 0, query: "x", skipped: 0)?.text, "No notes match “x”.")
        XCTAssertNil(SearchResultsSection.status(notes: 4, results: 2, query: "x", skipped: 0))
        for (notes, results) in [(0, 0), (4, 0), (4, 2)] {
            let status = SearchResultsSection.status(notes: notes, results: results, query: "x", skipped: 3)
            XCTAssertEqual(status?.tone, .attention)
            XCTAssertTrue(
                status?.text.contains("3 folders or notes could not be read") ?? false, "\(status?.text ?? "")")
            XCTAssertFalse(status?.text.contains("No notes match") ?? true)
            XCTAssertFalse(status?.text.contains("has no Markdown notes") ?? true)
        }
        let empty = BacklinkResult(links: [], skippedUnreadable: 1)
        XCTAssertTrue(empty.incompleteText.contains("1 folder or note could not be read"), empty.incompleteText)
    }
}
