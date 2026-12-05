import Foundation

/// What the note popup edits: today's daily note, a new fleeting note, another vault note or a Luuna ticket.
///
/// The popup draws `title`, `location` and `text` and calls `save()` only on ⌘S. The document's owner supplies the
/// save: a conflict-checked vault write (`NoteVault.save(_:to:expecting:)`) or a revision-checked `lu` command.
/// `phase` becomes `.saved` only once that save reports the text durably stored, so the popup never says "Saved"
/// early. The editor itself never writes anywhere.
@MainActor
final class QuickPanelNoteDocument: ObservableObject, Identifiable {
    enum Kind: Equatable, Sendable {
        case dailyNote
        case fleetingNote
        case note
        case ticket
    }

    enum Phase: Equatable, Sendable {
        case idle
        case saving
        /// Durably stored at this time.
        case saved(Date)
        /// Refused or failed: nothing was written and the editor keeps the text.
        case failed(String)
        /// The note or ticket changed since it was read: nothing was written.
        case conflict(String)
    }

    /// The title and text at the moment ⌘S was pressed.
    struct Snapshot: Equatable, Sendable {
        let title: String
        let text: String
    }

    enum SaveOutcome: Equatable, Sendable {
        /// Durably stored. A non-nil `location` replaces the header's (a created path, a ticket's new revision).
        case saved(location: String?)
        case failed(String)
        case conflict(String)
    }

    /// An owner-provided ⌘K action, such as reloading from disk or closing a ticket.
    struct Action: Identifiable {
        let id: String
        let title: String
        /// Key caps shown beside the title, for example "⇧⌘R"; empty for none.
        let keys: String
        let isDestructive: Bool
        let perform: @MainActor () async -> Void
    }

    let id = UUID()
    let kind: Kind
    /// Whether the popup lets the user edit `title` (a new fleeting note's name, a ticket's title). The owner turns it
    /// off with `lockTitle()` once a title change would be stored nowhere (a created fleeting note's path is fixed).
    @Published private(set) var titleIsEditable: Bool
    /// Shown in an empty editable title.
    let titlePlaceholder: String
    /// UTF-16 offset where the cursor starts, for example the end of the chosen section of today's note.
    let initialCursor: Int
    @Published var title: String
    @Published var text: String
    /// The exact destination shown in the popup's header: a vault-relative path, or the ticket and its revision.
    @Published private(set) var location: String
    @Published private(set) var phase: Phase = .idle
    /// True until the first successful save of something that does not exist yet (a new note or ticket).
    @Published private(set) var isNew: Bool
    /// Extra ⌘K actions; the owner may change them as the document changes.
    @Published var actions: [Action] = []

    private(set) var savedTitle: String
    private(set) var savedText: String
    private let saver: @MainActor (Snapshot) async -> SaveOutcome

    init(
        kind: Kind, title: String, titleIsEditable: Bool = false, titlePlaceholder: String = "",
        location: String, text: String, initialCursor: Int = 0, isNew: Bool = false,
        save: @escaping @MainActor (Snapshot) async -> SaveOutcome
    ) {
        self.kind = kind
        self.title = title
        self.titleIsEditable = titleIsEditable
        self.titlePlaceholder = titlePlaceholder
        self.location = location
        self.text = text
        self.initialCursor = initialCursor
        self.isNew = isNew
        self.savedTitle = title
        self.savedText = text
        self.saver = save
    }

    /// Typed since the last load or save. Compares bytes, not `String ==`, which treats canonically equivalent text
    /// as equal and would miss an edit that only changes Unicode normalization.
    var isDirty: Bool {
        !text.utf8.elementsEqual(savedText.utf8) || !title.utf8.elementsEqual(savedTitle.utf8)
    }

    var canSave: Bool { phase != .saving && (isDirty || isNew) }

    /// ⌘S: runs the owner's save on what is in the editor now. A second ⌘S while one runs does nothing.
    func save() async {
        guard canSave else { return }
        let snapshot = Snapshot(title: title, text: text)
        phase = .saving
        switch await saver(snapshot) {
        case .saved(let newLocation):
            savedTitle = snapshot.title
            savedText = snapshot.text
            if let newLocation { location = newLocation }
            isNew = false
            phase = .saved(Date())
        case .failed(let reason):
            phase = .failed(reason)
        case .conflict(let reason):
            phase = .conflict(reason)
        }
    }

    /// For the owner, after it has preserved any edits this drops: replaces the loaded title and text with what now
    /// exists, so the document is no longer new.
    func reload(title: String, text: String, location: String) {
        self.title = title
        self.text = text
        self.location = location
        savedTitle = title
        savedText = text
        isNew = false
        phase = .idle
    }

    /// For the owner: the title can no longer change.
    func lockTitle() {
        titleIsEditable = false
    }

    /// For the owner: the destination the next save will use (a new fleeting note's path follows its title).
    func updateLocation(_ location: String) {
        self.location = location
    }

    /// For the owner: shows why an owner action (reload, copy) did nothing. The text is kept.
    func report(failure reason: String) {
        phase = .failed(reason)
    }
}
