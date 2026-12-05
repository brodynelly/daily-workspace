import XCTest

@testable import DailyWorkspace

/// `QuickPanelNoteDocument.isDirty` compares bytes, so an edit that only changes Unicode normalization still counts.
@MainActor
final class QuickPanelNoteDocumentDirtyTests: XCTestCase {
    private func document(title: String = "Title", text: String) -> QuickPanelNoteDocument {
        QuickPanelNoteDocument(
            kind: .note, title: title, location: "00-inbox/note.md", text: text, save: { _ in .saved(location: nil) })
    }

    func testANormalizationOnlyTextChangeIsDirty() {
        let precomposed = "caf\u{E9}\n"
        let decomposed = "cafe\u{301}\n"
        XCTAssertEqual(precomposed, decomposed, "Swift String == treats these as equal")
        let note = document(text: precomposed)
        XCTAssertFalse(note.isDirty)
        note.text = decomposed
        XCTAssertTrue(note.isDirty)
        XCTAssertTrue(note.canSave)
    }

    func testANormalizationOnlyTitleChangeIsDirty() {
        let note = document(title: "Caf\u{E9}", text: "")
        note.title = "Cafe\u{301}"
        XCTAssertTrue(note.isDirty)
    }

    func testTheSameBytesAreClean() {
        let note = document(text: "a\r\nb")
        note.text = "a\r\n" + "b"
        XCTAssertFalse(note.isDirty)
    }
}
