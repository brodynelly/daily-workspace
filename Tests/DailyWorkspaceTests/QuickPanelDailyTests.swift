import DailyCore
import XCTest

@testable import DailyWorkspace

@MainActor
final class QuickPanelDailyTests: XCTestCase {
    private var root: URL!
    private var model: AppModel!

    override func setUp() async throws {
        root = try makeTemporaryVault(self)
        try write(
            #"{"folder": "250-daily", "format": "YYYY/MM-MMM/YYYY-MM-DD-dddd", "template": "templates/daily-note"}"#,
            to: root.appendingPathComponent(".obsidian/daily-notes.json"))
        try write("# {{title}}\n", to: root.appendingPathComponent("templates/daily-note.md"))
        try write("# Old idea\n", to: root.appendingPathComponent("00-inbox/old-idea.md"))
        try write("generated\n", to: root.appendingPathComponent("00-inbox/automation/run.md"))
        model = AppModel(dependencies: .test())
        model.useVault(at: root)
        XCTAssertNotNil(model.vaultSession.vault)
    }

    private var todayPath: String {
        get throws { "250-daily/" + (try MomentFormat().string("YYYY/MM-MMM/YYYY-MM-DD-dddd", for: Date())) + ".md" }
    }

    func testSlugAndFleetingNoteShape() {
        XCTAssertEqual(QuickPanelDaily.slug("  My Big Idea! (v2) "), "my-big-idea-v2")
        XCTAssertNil(QuickPanelDaily.slug("!!! 123"))
        let note = QuickPanelDaily.fleetingNote(
            title: "My Idea", body: "Body text", dailyPath: "250-daily/2026/11-Nov/2026-11-26-Thursday.md",
            now: Date(timeIntervalSince1970: 0))
        XCTAssertTrue(note.hasPrefix("---\ntype: note\ntags:\n  - capture\n---\n\n# My Idea\n\n## Captures\n\n- "))
        XCTAssertTrue(note.contains("\nBody text\n"))
        XCTAssertTrue(note.hasSuffix("Daily: [[250-daily/2026/11-Nov/2026-11-26-Thursday]]\n"))
    }

    func testListsTodayAndOnlyTopLevelInboxNotes() throws {
        let daily = QuickPanelDaily()
        daily.load(model: model)
        XCTAssertNil(daily.unavailable)
        XCTAssertEqual(daily.entries.first?.id, try todayPath)
        XCTAssertEqual(daily.entries.first?.exists, false)
        XCTAssertEqual(daily.entries.filter { $0.kind == .inbox }.map(\.id), ["00-inbox/old-idea.md"])
    }

    func testAppendToTodayWritesOnlyAfterConfirmation() throws {
        let daily = QuickPanelDaily()
        daily.load(model: model)
        daily.begin(.today)
        daily.body = "Called the bank"
        daily.prepareReview(model: model)
        let review = try XCTUnwrap(daily.review)
        XCTAssertEqual(review.path, try todayPath)
        XCTAssertEqual(review.added, "- Called the bank")
        let url = root.appendingPathComponent(try todayPath)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path), "Review never writes")

        XCTAssertEqual(daily.confirm(model: model), try todayPath)
        XCTAssertTrue(try contents(of: url).contains("- Called the bank\n"))
        XCTAssertNil(daily.composing)
        XCTAssertEqual(daily.body, "")
        XCTAssertEqual(daily.status, "Saved to \(try todayPath)")
        XCTAssertEqual(daily.entries.first?.exists, true)
    }

    func testFleetingNoteIsNewOnlyAndNeverOverwrites() throws {
        let daily = QuickPanelDaily()
        daily.load(model: model)
        daily.begin(.fleeting)
        XCTAssertTrue(daily.editingTitle)
        daily.title = "Old Idea"
        daily.body = "Second thought"
        daily.prepareReview(model: model)
        XCTAssertNil(daily.review, "An existing inbox note is never replaced")
        XCTAssertTrue(daily.statusIsError)
        XCTAssertEqual(try contents(of: root.appendingPathComponent("00-inbox/old-idea.md")), "# Old idea\n")

        daily.title = "Fresh Idea"
        daily.prepareReview(model: model)
        XCTAssertEqual(daily.review?.path, "00-inbox/fresh-idea.md")
        XCTAssertEqual(daily.confirm(model: model), "00-inbox/fresh-idea.md")
        let saved = try contents(of: root.appendingPathComponent("00-inbox/fresh-idea.md"))
        XCTAssertTrue(saved.contains("# Fresh Idea\n") && saved.contains("Second thought"))
        XCTAssertTrue(saved.contains("Daily: [[" + String(try todayPath.dropLast(3)) + "]]"))
    }

    private static let dailyNote = """
        ---
        type: daily
        ---

        # Today

        ## Daily Note

        ## Work

        - Existing item

        ## Shutdown

        - Return address

        """

    func testInsertingUnderSectionsKeepsTheNotesShape() {
        let text = Self.dailyNote
        XCTAssertEqual(QuickPanelDaily.sections(in: text), ["Daily Note", "Work", "Shutdown"])
        let empty = QuickPanelDaily.inserting("- one", under: "Daily Note", in: text)
        XCTAssertTrue(empty?.contains("## Daily Note\n\n- one\n\n## Work\n") == true)
        let work = QuickPanelDaily.inserting("- two", under: "Work", in: text)
        XCTAssertTrue(work?.contains("- Existing item\n- two\n\n## Shutdown") == true)
        XCTAssertTrue(QuickPanelDaily.inserting("- end", under: "End of note", in: text)?.hasSuffix("- end\n") == true)
        XCTAssertNil(QuickPanelDaily.inserting("- x", under: "Gone", in: text))
        XCTAssertEqual(QuickPanelDaily.listItem("a\nb"), "- a\n  b")
        let crlf = text.replacingOccurrences(of: "\n", with: "\r\n")
        XCTAssertFalse(
            QuickPanelDaily.inserting("- one", under: "Daily Note", in: crlf)?.contains(where: { $0 == "\n" }) == true,
            "CRLF notes stay CRLF")
    }

    func testAddsUnderTheChosenSectionOfTodaysNoteAfterReview() throws {
        let url = root.appendingPathComponent(try todayPath)
        try write(Self.dailyNote, to: url)
        let daily = QuickPanelDaily()
        daily.load(model: model)
        XCTAssertEqual(daily.sections, ["Daily Note", "Work", "Shutdown", "End of note"])
        XCTAssertEqual(daily.section, "Daily Note", "Daily Note is the default place")
        daily.begin(.today)
        daily.cycleSection()
        XCTAssertEqual(daily.section, "Work")
        daily.body = "Shipped the panel"
        daily.prepareReview(model: model)
        XCTAssertEqual(daily.review?.note, "Under ## Work")
        XCTAssertEqual(try contents(of: url), Self.dailyNote, "Review never writes")

        try write(Self.dailyNote + "edited elsewhere\n", to: url)
        XCTAssertNil(daily.confirm(model: model), "A note changed after the review is not overwritten")
        XCTAssertTrue(daily.statusIsError)
        XCTAssertEqual(daily.body, "Shipped the panel", "The draft is kept")

        daily.prepareReview(model: model)
        XCTAssertNotNil(daily.confirm(model: model))
        XCTAssertTrue(try contents(of: url).contains("- Existing item\n- Shipped the panel\n\n## Shutdown"))
        XCTAssertTrue(try contents(of: url).hasSuffix("edited elsewhere\n"))
        XCTAssertEqual(daily.section, "Work", "The chosen section is remembered")
    }

    func testANewDailyNoteIsSavedOnlyWhereItWasReviewed() throws {
        let daily = QuickPanelDaily()
        daily.load(model: model)
        daily.begin(.today)
        daily.body = "Reviewed here"
        daily.prepareReview(model: model)
        XCTAssertEqual(daily.review?.path, try todayPath)
        try write(
            #"{"folder": "260-daily", "format": "YYYY-MM-DD", "template": "templates/daily-note"}"#,
            to: root.appendingPathComponent(".obsidian/daily-notes.json"))

        XCTAssertNil(daily.confirm(model: model), "A moved destination needs a new review")
        XCTAssertTrue(daily.statusIsError)
        XCTAssertEqual(daily.body, "Reviewed here")
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("260-daily").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent(try todayPath).path))
    }

    func testAnExcludedDailyNoteFolderIsNeverRead() throws {
        try write(
            #"{"folder": "_private", "format": "YYYY-MM-DD", "template": "templates/daily-note"}"#,
            to: root.appendingPathComponent(".obsidian/daily-notes.json"))
        let path = "_private/" + (try MomentFormat().string("YYYY-MM-DD", for: Date())) + ".md"
        try write("# Today\n\n## Secret heading\n", to: root.appendingPathComponent(path))
        let daily = QuickPanelDaily()
        daily.load(model: model)
        XCTAssertEqual(daily.sections, [], "No heading of an excluded note reaches the picker")
        daily.begin(.today)
        daily.body = "Something"
        daily.prepareReview(model: model)
        XCTAssertNil(daily.review)
        XCTAssertTrue(daily.statusIsError)
    }

    func testPanelKeysComposeReviewAndSave() throws {
        let panel = QuickPanelController()
        panel.model = model
        XCTAssertTrue(panel.handleKey(keyCode: 0, characters: "n"))
        XCTAssertEqual(panel.currentRoute, .daily)
        XCTAssertEqual(panel.rows.first?.id, "daily:\(try todayPath)")
        XCTAssertTrue(panel.handleKey(keyCode: 0, characters: "a"))
        XCTAssertEqual(panel.daily.composing, .today)
        XCTAssertFalse(panel.handleKey(keyCode: 0, characters: "j"), "Typing goes to the composer field")
        panel.daily.body = "From the panel"
        XCTAssertTrue(panel.handleKey(keyCode: 36))
        XCTAssertNotNil(panel.daily.review)
        XCTAssertTrue(panel.handleKey(keyCode: 0, characters: "n"))
        XCTAssertNil(panel.daily.review, "n returns to editing without saving")
        XCTAssertTrue(panel.handleKey(keyCode: 36))
        XCTAssertTrue(panel.handleKey(keyCode: 0, characters: "y"))
        XCTAssertTrue(try contents(of: root.appendingPathComponent(try todayPath)).contains("- From the panel"))
        XCTAssertEqual(panel.daily.preview?.contains("- From the panel"), true)
        XCTAssertTrue(panel.handleKey(keyCode: 53))
        XCTAssertEqual(panel.currentRoute, .home)
    }
}
