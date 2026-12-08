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

    /// A panel on the Daily screen whose popup opens nowhere: presented notes are collected instead.
    private func dailyPanel() throws -> (QuickPanelController, () -> [QuickPanelNoteDocument]) {
        let panel = QuickPanelController()
        panel.model = model
        var presented: [QuickPanelNoteDocument] = []
        panel.daily.presentNote = { presented.append($0) }
        panel.daily.recovery = { _ in FakeRecovery() }
        panel.daily.copyText = { _ in }
        XCTAssertTrue(panel.handleKey(keyCode: 0, characters: "n"))
        XCTAssertEqual(panel.currentRoute, .daily)
        return (panel, { presented })
    }

    func testSlugAndFleetingNoteShape() {
        XCTAssertEqual(QuickPanelDaily.slug("  My Big Idea! (v2) "), "my-big-idea-v2")
        XCTAssertNil(QuickPanelDaily.slug("!!! 123"))
        let note = QuickPanelDaily.fleetingNote(
            title: "My Idea", dailyPath: "250-daily/2026/11-Nov/2026-11-26-Thursday.md",
            now: Date(timeIntervalSince1970: 0))
        XCTAssertTrue(note.hasPrefix("---\ntype: note\ntags:\n  - capture\n---\n\n# My Idea\n\n## Captures\n\n- "))
        XCTAssertTrue(note.hasSuffix("\nDaily: [[250-daily/2026/11-Nov/2026-11-26-Thursday]]\n\n"))
        let untitled = QuickPanelDaily.fleetingNote(title: "", dailyPath: nil, now: Date())
        XCTAssertTrue(untitled.contains("---\n\n# \n\n## Captures\n"))
        XCTAssertFalse(untitled.contains("Daily:"))
    }

    func testRetitledChangesOnlyAnUntouchedTitleHeading() {
        let note = "---\ntype: note\n# yaml comment\n---\n\n# Old\r\n\nbody\n# Old\n"
        XCTAssertEqual(
            QuickPanelDaily.retitled(note, from: "Old", to: "New"),
            "---\ntype: note\n# yaml comment\n---\n\n# New\r\n\nbody\n# Old\n",
            "Only the first heading after the front matter; its CRLF stays")
        XCTAssertNil(QuickPanelDaily.retitled(note, from: "Other", to: "New"), "A heading edited by hand stays")
        XCTAssertNil(QuickPanelDaily.retitled(note, from: "Old", to: " Old "), "No change, no rewrite")
        XCTAssertEqual(QuickPanelDaily.retitled("# \nx\n", from: "", to: "Two\nLines"), "# Two Lines\nx\n")
        XCTAssertNil(QuickPanelDaily.retitled("x\n## Sub\n", from: "", to: "T"), "No title heading, no change")
    }

    func testDailyCursorSitsAtTheEndOfTheDailyNoteSection() {
        XCTAssertEqual(QuickPanelDaily.cursor(afterSection: "Daily Note", in: "# T\n\n## Work\n- a\n"), 17)
        let empty = "# T\r\n\r\n## Daily Note\r\n\r\n## Work\r\n"
        XCTAssertEqual(
            (empty as NSString).substring(to: QuickPanelDaily.cursor(afterSection: "Daily Note", in: empty)),
            "# T\r\n\r\n## Daily Note")
        let bom = "\u{FEFF}## Other\n## Daily Note\n- x\n# Next\n- y\n"
        XCTAssertTrue(
            (bom as NSString).substring(to: QuickPanelDaily.cursor(afterSection: "Daily Note", in: bom))
                .hasSuffix("- x"))
    }

    func testListsTodayAndOnlyTopLevelInboxNotes() throws {
        let daily = QuickPanelDaily()
        daily.load(model: model)
        XCTAssertNil(daily.unavailable)
        XCTAssertEqual(daily.entries.first?.id, try todayPath)
        XCTAssertEqual(daily.entries.first?.exists, false)
        XCTAssertEqual(daily.entries.filter { $0.kind == .inbox }.map(\.id), ["00-inbox/old-idea.md"])
    }

    func testListsOneRowPerPathWhenDailyDatesAndInboxOverlap() throws {
        try write(
            #"{"folder": "00-inbox", "format": "[shared-note]"}"#,
            to: root.appendingPathComponent(".obsidian/daily-notes.json"))
        try write("Daily note\n", to: root.appendingPathComponent("00-inbox/shared-note.md"))
        let daily = QuickPanelDaily()
        daily.load(model: model)
        let dailyRows = daily.entries.filter { $0.id == "00-inbox/shared-note.md" }
        XCTAssertEqual(dailyRows.map(\.kind), [.daily(isToday: true)])
    }

    func testKeysOpenNotesInThePopupEditor() throws {
        let (panel, presented) = try dailyPanel()
        XCTAssertEqual(panel.rows.first?.id, "daily:\(try todayPath)")

        XCTAssertTrue(panel.handleKey(keyCode: 0, characters: "a"))
        let today = try XCTUnwrap(presented().last)
        XCTAssertEqual(today.kind, .dailyNote)
        XCTAssertEqual(today.location, try todayPath)
        XCTAssertTrue(today.isNew)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent(try todayPath).path))

        XCTAssertTrue(panel.handleKey(keyCode: 0, characters: "f"))
        let fleeting = try XCTUnwrap(presented().last)
        XCTAssertEqual(fleeting.kind, .fleetingNote)
        XCTAssertTrue(fleeting.titleIsEditable)

        let inbox = try XCTUnwrap(panel.rows.firstIndex { $0.id == "daily:00-inbox/old-idea.md" })
        panel.select(inbox)
        XCTAssertTrue(panel.handleKey(keyCode: 36))
        XCTAssertEqual(presented().last?.kind, .note)
        XCTAssertEqual(presented().last?.location, "00-inbox/old-idea.md")
        XCTAssertEqual(presented().last?.text, "# Old idea\n")
        XCTAssertTrue(panel.handleKey(keyCode: 0, characters: "e"))
        XCTAssertEqual(presented().count, 4)
        XCTAssertEqual(presented().last?.location, "00-inbox/old-idea.md")

        XCTAssertTrue(panel.handleKey(keyCode: 0, characters: "j"), "j moves; nothing types into a composer")
        XCTAssertTrue(panel.handleKey(keyCode: 53))
        XCTAssertEqual(panel.currentRoute, .home)
    }

    func testASavedFleetingNoteRefreshesTheListAndPreview() async throws {
        let (panel, presented) = try dailyPanel()
        XCTAssertTrue(panel.handleKey(keyCode: 0, characters: "f"))
        let document = try XCTUnwrap(presented().last)
        document.title = "Fresh Idea"
        document.text += "From the popup\n"
        await document.save()
        guard case .saved = document.phase else { return XCTFail("Not saved: \(document.phase)") }
        XCTAssertEqual(
            try contents(of: root.appendingPathComponent("00-inbox/fresh-idea.md")), document.text)
        XCTAssertEqual(panel.selectedDailyEntry?.id, "00-inbox/fresh-idea.md", "The saved note is listed and selected")
        await panel.daily.previewTask?.value
        XCTAssertEqual(panel.daily.preview, document.text)
    }

    func testAnExcludedDailyNoteFolderIsNeverReadOrWritten() throws {
        try write(
            #"{"folder": "_private", "format": "YYYY-MM-DD", "template": "templates/daily-note"}"#,
            to: root.appendingPathComponent(".obsidian/daily-notes.json"))
        let path = "_private/" + (try MomentFormat().string("YYYY-MM-DD", for: Date())) + ".md"
        try write("# Today\n\n## Secret heading\n", to: root.appendingPathComponent(path))
        let (panel, presented) = try dailyPanel()
        XCTAssertNotNil(panel.daily.unavailable)
        XCTAssertTrue(panel.handleKey(keyCode: 0, characters: "a"))
        XCTAssertTrue(presented().isEmpty, "Nothing opens")
        XCTAssertNotNil(panel.error, "The panel says why")
        XCTAssertEqual(try contents(of: root.appendingPathComponent(path)), "# Today\n\n## Secret heading\n")
    }

    func testFooterHintsNameWhatEachKeyDoes() throws {
        let (panel, _) = try dailyPanel()
        let hints = Dictionary(try XCTUnwrap(panel.dailyHints), uniquingKeysWith: { first, _ in first })
        XCTAssertEqual(hints["↵"], "Edit")
        XCTAssertEqual(hints["a"], "Add to today")
        XCTAssertEqual(hints["f"], "Fleeting note")
        XCTAssertEqual(panel.vimHints.prefix(3).map(\.0), ["↵", "a", "f"], "Daily always shows its own hints")
    }

    func testReturnInTheSearchFieldAndOpenSelectionEditTheNote() throws {
        let (panel, presented) = try dailyPanel()
        let inbox = try XCTUnwrap(panel.rows.firstIndex { $0.id == "daily:00-inbox/old-idea.md" })
        panel.select(inbox)
        panel.focusSearch()
        XCTAssertEqual(panel.dailyHints?.first { $0.0 == "↵" }?.1, "Edit", "Search mode names what Return does")
        XCTAssertTrue(panel.handleKey(keyCode: 36))
        XCTAssertEqual(presented().last?.location, "00-inbox/old-idea.md")
        panel.performMenuCommand("open")
        XCTAssertEqual(presented().count, 2)
        XCTAssertEqual(presented().last?.location, "00-inbox/old-idea.md")

        XCTAssertFalse(panel.paletteItems.contains { $0.id == "alternate" }, "No workspace actions on Daily")
        XCTAssertFalse(panel.menuChoices(named: "File").contains { $0.command == "alternate" })
        XCTAssertEqual(panel.paletteItems.first { $0.id == "note:today" }?.keys, "a")
        panel.navigate(to: .home)
        XCTAssertTrue(panel.paletteItems.contains { $0.id == "alternate" })
    }

}

extension QuickPanelDailyTests {
    func testTheViewsSelectionTaskNeverRestartsAReadAlreadyUnderway() async throws {
        try write("# Kept\n", to: root.appendingPathComponent("00-inbox/kept.md"))
        let (panel, _) = try dailyPanel()
        let row = try XCTUnwrap(panel.rows.firstIndex { $0.id == "daily:00-inbox/kept.md" })
        panel.select(row)
        panel.loadDailyPreview()
        let read = try XCTUnwrap(panel.daily.previewTask)
        panel.loadDailyPreview(reload: false)
        XCTAssertFalse(read.isCancelled, "The selection task leaves the controller's read alone")
        await read.value
        XCTAssertEqual(panel.daily.preview, "# Kept\n")
        panel.loadDailyPreview()
        XCTAssertTrue(read.isCancelled || panel.daily.previewTask != read, "An explicit reload reads again")
    }

    func testPreviewScrollsCRLFNotesByTheirSourceLines() async throws {
        let lines = (0..<40).map { "- line \($0)" }
        try write(lines.joined(separator: "\r\n") + "\r\n", to: root.appendingPathComponent("00-inbox/crlf.md"))
        let (panel, _) = try dailyPanel()
        let row = try XCTUnwrap(panel.rows.firstIndex { $0.id == "daily:00-inbox/crlf.md" })
        panel.select(row)
        panel.loadDailyPreview()
        await panel.daily.previewTask?.value
        XCTAssertEqual(panel.daily.preview?.hasPrefix("- line 0\r\n"), true)
        XCTAssertTrue(panel.handleKey(keyCode: 2, characters: "d", modifiers: .control))
        XCTAssertEqual(panel.daily.previewScroll, 15)
        XCTAssertTrue(panel.handleKey(keyCode: 0, characters: "J"))
        XCTAssertEqual(panel.daily.previewScroll, 18)
        panel.daily.scrollPreview(by: 1_000)
        XCTAssertEqual(
            panel.daily.previewScroll, QuickPanelMarkdownDocument.sourceLines(panel.daily.preview ?? "").count - 1,
            "The last source line, counted as the Markdown view counts them")
    }

    func testPaletteOpensTheEditorFromAnyPage() throws {
        let panel = QuickPanelController()
        panel.model = model
        var presented: [QuickPanelNoteDocument] = []
        panel.daily.presentNote = { presented.append($0) }
        XCTAssertEqual(panel.currentRoute, .home)
        let today = try XCTUnwrap(panel.paletteItems.first { $0.id == "note:today" })
        XCTAssertEqual(today.title, "Add to Today's Note")
        XCTAssertEqual(today.keys, "", "a does something else off the Daily screen")
        today.perform()
        XCTAssertEqual(presented.last?.kind, .dailyNote)
        panel.paletteItems.first { $0.id == "note:fleeting" }?.perform()
        XCTAssertEqual(presented.last?.kind, .fleetingNote)
        panel.performMenuCommand("note:fleeting")
        XCTAssertEqual(presented.count, 3)
    }

    func testPreviewUsesAByteLimitAndNewestSelection() async throws {
        let oversizedPath = "00-inbox/large.md"
        try write(
            String(repeating: "é", count: QuickPanelMarkdownFile.maxBytes / 2 + 1),
            to: root.appendingPathComponent(oversizedPath))
        let (panel, _) = try dailyPanel()
        panel.select(try XCTUnwrap(panel.rows.firstIndex { $0.id == "daily:\(oversizedPath)" }))
        panel.loadDailyPreview()
        await panel.daily.previewTask?.value
        XCTAssertNil(panel.daily.preview)
        XCTAssertTrue(panel.daily.previewNote?.hasPrefix("Too large to preview") == true)

        panel.loadDailyPreview()
        let previous = panel.daily.previewTask
        panel.select(try XCTUnwrap(panel.rows.firstIndex { $0.id == "daily:00-inbox/old-idea.md" }))
        panel.loadDailyPreview()
        await panel.daily.previewTask?.value
        await previous?.value
        XCTAssertEqual(panel.daily.previewPath, "00-inbox/old-idea.md")
        XCTAssertEqual(panel.daily.preview, "# Old idea\n")
    }

    func testSelectionOnlyPreviewClearsTextWhenOpenEditorExceedsByteLimit() throws {
        let daily = QuickPanelDaily()
        daily.load(model: model)
        let path = "00-inbox/old-idea.md"
        let entry = try XCTUnwrap(daily.entries.first { $0.id == path })
        model.openNote(path)
        model.document.userEdited("# Unsaved idea\n")
        daily.loadPreview(entry, model: model)
        XCTAssertEqual(daily.preview, "# Unsaved idea\n")

        model.document.userEdited(String(repeating: "é", count: QuickPanelMarkdownFile.maxBytes / 2 + 1))
        daily.loadPreview(entry, model: model, reload: false)

        XCTAssertNil(daily.preview, "The previous text must not hide the size-limit refusal")
        XCTAssertTrue(daily.previewNote?.hasPrefix("Too large to preview") == true)
        XCTAssertNil(daily.previewTask, "Open-editor previews do not start disk reads")
        XCTAssertEqual(try contents(of: root.appendingPathComponent(path)), "# Old idea\n")
    }

    func testOpenEditorWinsOverAPendingDiskPreview() async throws {
        let (panel, _) = try dailyPanel()
        let path = "00-inbox/old-idea.md"
        panel.select(try XCTUnwrap(panel.rows.firstIndex { $0.id == "daily:\(path)" }))
        panel.loadDailyPreview()
        let pending = try XCTUnwrap(panel.daily.previewTask)
        model.openNote(path)
        model.document.userEdited("# Unsaved idea\n")

        await pending.value
        XCTAssertEqual(panel.daily.preview, "# Unsaved idea\n")
        XCTAssertEqual(try contents(of: root.appendingPathComponent(path)), "# Old idea\n")
    }
}
