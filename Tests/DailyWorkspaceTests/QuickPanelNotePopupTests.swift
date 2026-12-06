import AppKit
import SwiftUI
import XCTest

@testable import DailyWorkspace

private typealias Saver = @MainActor (QuickPanelNoteDocument.Snapshot) async -> QuickPanelNoteDocument.SaveOutcome

/// The popup window and its close ask: where it opens, which document it keeps, and closing, quitting and saving
/// only once typed text is stored or discarded.
@MainActor
final class QuickPanelNotePopupTests: XCTestCase {
    private func note(
        _ text: String, cursor: Int = 0, kind: QuickPanelNoteDocument.Kind = .note, location: String = "a.md",
        isNew: Bool = false, save: @escaping Saver = { _ in .saved(location: nil) }
    ) -> QuickPanelNoteDocument {
        QuickPanelNoteDocument(
            kind: kind, title: "T", location: location, text: text, initialCursor: cursor, isNew: isNew, save: save)
    }

    func testPopupLaysOutOffscreenAndOpensCentredOrWhereItWasLeft() {
        let editor = QuickPanelNoteEditor(document: note("# Hi\n- [ ] a"))
        let host = NSHostingView(rootView: QuickPanelNotePopupView(editor: editor, document: editor.document))
        host.frame = NSRect(origin: .zero, size: QuickPanelNotePopupController.defaultSize)
        host.layoutSubtreeIfNeeded()
        XCTAssertTrue(editor.scrollView.isDescendant(of: host), "the body hosts the editor's own text view")
        let area = NSRect(x: 0, y: 0, width: 1440, height: 900)
        let moved = NSRect(x: 40, y: 50, width: 700, height: 600)
        let frames = [nil, moved, moved.offsetBy(dx: 5000, dy: 0)].map {
            QuickPanelNotePopupController.frame(remembered: $0, in: area).origin
        }
        XCTAssertEqual(frames, [NSPoint(x: 410, y: 170), moved.origin, NSPoint(x: 370, y: 150)])
    }

    /// Another load of the open note or ticket keeps the open one (and what was typed in it).
    func testPresentingTheOpenDocumentAgainKeepsIt() {
        let open = note("typed")
        let same = QuickPanelNotePopupController.isSameDocument
        XCTAssertTrue(same(open, open))
        XCTAssertTrue(same(open, note("read again")), "the same kind and location")
        XCTAssertFalse(same(open, note("", kind: .ticket)), "another kind")
        XCTAssertFalse(same(open, note("", location: "b.md")))
        XCTAssertFalse(same(note("", location: ""), note("", location: "")), "no location to compare")
    }

    /// Nothing typed (a new note's own text included) closes and quits at once; typed text asks first, and
    /// Discard reverts it. With no popup on screen the app quits.
    func testClosingAndQuittingAskOnlyWhenTypedTextWouldBeLost() {
        var closed = 0
        for document in [note("a"), note("from the panel", kind: .fleetingNote, isNew: true)] {
            let editor = QuickPanelNoteEditor(document: document)
            editor.onClose = { closed += 1 }
            XCTAssertFalse(editor.askBeforeQuitting())
            editor.requestClose()
        }
        XCTAssertEqual(closed, 2)
        let document = note("a")
        let editor = QuickPanelNoteEditor(document: document)
        editor.onClose = { closed += 1 }
        document.text = "ab"
        editor.requestClose()
        XCTAssertNotNil(editor.pending)
        editor.resolve(.keepEditing)
        XCTAssertNil(editor.pending)
        XCTAssertTrue(editor.askBeforeQuitting(), "the quit waits for the ask")
        guard case .close = editor.pending else { return XCTFail("quitting asks to save before closing") }
        editor.resolve(.discard)
        XCTAssertEqual(closed, 3)
        XCTAssertEqual(document.text, "a")
        XCTAssertFalse(QuickPanelNotePopupController().prepareToQuit(), "a popup that is not on screen never asks")
        XCTAssertFalse(QuickPanelNotePopup.prepareToQuit())
    }

    /// The ask's Save finishes only once the text is stored, and a close or replace asked for meanwhile waits for
    /// it: run after a stored save, asked about after a failed one.
    func testSaveFinishesTheNewestRequestOnlyOnceTheTextIsStored() async {
        let store = SaveRecorder(outcome: .failed("Disk full"))
        let document = note("from the panel", kind: .fleetingNote, location: "inbox/new.md", isNew: true) {
            store.snapshots.append($0)
            return store.outcome
        }
        var (closed, replaced) = (0, nil as QuickPanelNoteDocument?)
        let editor = QuickPanelNoteEditor(document: document)
        editor.onClose = { closed += 1 }
        editor.onReplace = { replaced = $0 }
        func save(then request: () -> Void) async {
            editor.resolve(.save)
            request()
            for _ in 0..<200 where editor.isResolving { try? await Task.sleep(for: .milliseconds(5)) }
        }
        document.text += " typed"
        let next = note("")
        editor.requestReplace(with: next)
        await save { editor.requestClose() }
        XCTAssertEqual(document.phase, .failed("Disk full"))
        guard case .close = editor.pending else { return XCTFail("the close asked during the save asks next") }
        store.outcome = .saved(location: "inbox/Saved.md")
        await save { editor.requestReplace(with: next) }
        XCTAssertTrue(replaced === next, "the newest request runs once the text is stored")
        XCTAssertEqual(closed, 0)
        XCTAssertEqual(store.snapshots.map(\.text), ["from the panel typed", "from the panel typed"])
        XCTAssertEqual(document.location, "inbox/Saved.md")
    }
}

/// The save outcome a test document returns, and the snapshots it was asked to save.
@MainActor
private final class SaveRecorder {
    var outcome: QuickPanelNoteDocument.SaveOutcome
    var snapshots: [QuickPanelNoteDocument.Snapshot] = []

    init(outcome: QuickPanelNoteDocument.SaveOutcome) { self.outcome = outcome }
}
