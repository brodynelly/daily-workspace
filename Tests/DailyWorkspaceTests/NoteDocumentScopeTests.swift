import DailyCore
import XCTest

@testable import DailyWorkspace

/// The open note's writes stay inside the vault and inside `VaultScope.standard`, however the note was opened.
@MainActor
final class NoteDocumentScopeTests: XCTestCase {
    private var root: URL!
    private var document: NoteDocument!

    override func setUp() async throws {
        root = try makeTemporaryVault(self)
        document = NoteDocument(recovery: FakeRecovery(), autosaveDelay: .seconds(60))
        document.attach(NoteVault(root: root))
    }

    func testBrowseOnlyNotesOpenReadOnlyAndNoEditReachesDisk() throws {
        let browseOnly = ["04-archive/old.md", "templates/daily.md", "_private/x.md", "p/plan-board.md"]
        for path in browseOnly {
            let url = root.appendingPathComponent(path)
            try write("original\n", to: url)
            XCTAssertEqual(try document.open(relativePath: path, createIfMissing: false, initialText: ""), .opened)
            XCTAssertTrue(document.isReadOnly, path)
            XCTAssertNotNil(document.readOnlyReason, path)

            document.userEdited("typed\n")
            document.saveNow()
            XCTAssertFalse(document.append("- idea\n"), path)
            let snapshot = try XCTUnwrap(try NoteVault(root: root).currentSnapshot(of: url))
            XCTAssertThrowsError(try document.applyReviewed("reviewed\n", expecting: snapshot), path)

            XCTAssertEqual(document.text, "original\n", path)
            XCTAssertEqual(document.saveState, .clean, path)
            XCTAssertEqual(try contents(of: url), "original\n", path)
            XCTAssertTrue(document.flushBeforeSwitching(), "a read-only note never blocks switching")
        }

        let editable = root.appendingPathComponent("notes/ok.md")
        try write("original\n", to: editable)
        try document.open(relativePath: "notes/ok.md", createIfMissing: false, initialText: "")
        XCTAssertFalse(document.isReadOnly)
        document.userEdited("typed\n")
        document.saveNow()
        XCTAssertEqual(try contents(of: editable), "typed\n")
    }

    func testOpenNeverCreatesANoteThatWouldBeReadOnly() throws {
        for path in ["_daily/new.md", "templates/new.md"] {
            XCTAssertThrowsError(try document.open(relativePath: path, createIfMissing: true, initialText: "x"), path)
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), [])
        XCTAssertNil(document.url)
    }

    func testKeepMineThroughAFolderThatNowLeadsOutsideSaysSoAndWritesNothing() throws {
        let outside = try makeTemporaryVault(self)
        let recovery = FakeRecovery()
        let editor = NoteDocument(recovery: recovery, autosaveDelay: .seconds(60))
        editor.attach(NoteVault(root: root))
        try write("inside\n", to: root.appendingPathComponent("Daily/note.md"))
        try editor.open(relativePath: "Daily/note.md", createIfMissing: false, initialText: "")
        editor.userEdited("mine\n")
        try write("theirs\n", to: root.appendingPathComponent("Daily/note.md"))
        editor.checkExternalChange()
        XCTAssertEqual(editor.saveState, .conflict)
        try write("outside\n", to: outside.appendingPathComponent("note.md"))
        try FileManager.default.removeItem(at: root.appendingPathComponent("Daily"))
        try FileManager.default.createSymbolicLink(
            at: root.appendingPathComponent("Daily"), withDestinationURL: outside)

        editor.resolveConflictByKeepingMine()

        XCTAssertEqual(editor.message, NoteDocument.leftVaultMessage)
        XCTAssertEqual(editor.text, "mine\n")
        XCTAssertEqual(editor.saveState, .conflict)
        XCTAssertTrue(recovery.stashed.isEmpty)
        XCTAssertEqual(try contents(of: outside.appendingPathComponent("note.md")), "outside\n")
    }

    func testWriteRefusalIsTheStandardScope() throws {
        let vault = NoteVault(root: root)
        XCTAssertNil(NoteDocument.writeRefusal(for: "notes/ok.md", in: vault))
        XCTAssertNil(NoteDocument.writeRefusal(for: "root-note.md", in: vault))
        for path in [
            "04-archive/old.md", "templates/t.md", "_private/x.md", "p/plan-board.md", "00-inbox/automation/a.md",
        ] {
            XCTAssertNotNil(NoteDocument.writeRefusal(for: path, in: vault), path)
        }
        try write("x\n", to: root.appendingPathComponent("repo/.git/HEAD"))
        XCTAssertNotNil(NoteDocument.writeRefusal(for: "repo/notes.md", in: vault), "nested repository")
        XCTAssertEqual(NoteDocument.writeRefusal(for: "../outside.md", in: vault), NoteDocument.leftVaultMessage)
        XCTAssertEqual(NoteDocument.writeRefusal(for: nil, in: vault), NoteDocument.leftVaultMessage)
    }

    func testNoteWhoseFolderBecomesALinkOutsideTheVaultIsNeitherReadNorSaved() throws {
        let outside = try makeTemporaryVault(self)
        let outsideNote = outside.appendingPathComponent("note.md")
        try write("inside\n", to: root.appendingPathComponent("Daily/note.md"))
        try document.open(relativePath: "Daily/note.md", createIfMissing: false, initialText: "")
        try write("outside\n", to: outsideNote)
        try FileManager.default.removeItem(at: root.appendingPathComponent("Daily"))
        try FileManager.default.createSymbolicLink(
            at: root.appendingPathComponent("Daily"), withDestinationURL: outside)

        document.checkExternalChange()
        XCTAssertEqual(document.text, "inside\n", "the poll must not read through the link")
        XCTAssertEqual(document.message, NoteDocument.leftVaultMessage)

        document.userEdited("mine\n")
        document.saveNow()
        XCTAssertEqual(document.text, "mine\n", "the editor keeps its text")
        XCTAssertEqual(document.saveState, .failed(NoteDocument.leftVaultMessage))
        XCTAssertEqual(try contents(of: outsideNote), "outside\n")
        XCTAssertFalse(document.flushBeforeSwitching())
    }
}
