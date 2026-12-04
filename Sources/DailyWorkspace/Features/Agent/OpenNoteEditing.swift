import DailyCore

/// The note open in the editor, so an Assistant change to it goes through the editor and never races it.
@MainActor
protocol OpenNoteEditing: AnyObject {
    var relativePath: String? { get }
    var text: String { get }
    var hasUnsavedEdits: Bool { get }
    func applyReviewed(_ reviewedText: String, expecting expected: FileSnapshot) throws
}

extension NoteDocument: OpenNoteEditing {
    var hasUnsavedEdits: Bool { saveState != .clean }
}
