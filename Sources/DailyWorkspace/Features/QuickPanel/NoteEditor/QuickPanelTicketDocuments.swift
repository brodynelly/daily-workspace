import DailyCore
import Foundation

/// A new ticket's popup text: the intent, then its acceptance criteria as a Markdown list under the last
/// "## Acceptance criteria" heading. Only list items belong under that heading.
struct QuickPanelTicketText: Equatable {
    static let heading = "## Acceptance criteria"

    let intent: String
    /// The list items under the heading, exactly as typed after their marker, or nil when there is no such heading.
    let criteria: [String]?
    /// Text under the heading that is not a list item (plain text after the list, or another heading). It belongs to
    /// no field, so a save refuses it rather than appending it to a criterion or dropping it.
    let hasStrayText: Bool

    init(intent: String, criteria: [String]?, hasStrayText: Bool = false) {
        self.intent = intent
        self.criteria = criteria
        self.hasStrayText = hasStrayText
    }

    /// Splits at the last "Acceptance criteria" heading (any level). Each list item (`-`, `*`, `+`, `1.`) after it
    /// is one criterion, its text kept as typed (a leading `[ ] ` stays). The list ends at a blank line or the next
    /// heading; any plain text under the heading marks the text as stray, never joining the item above it.
    init(parsing text: String) {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        guard let index = lines.lastIndex(where: Self.isHeading) else {
            self.init(intent: text.trimmingCharacters(in: .whitespacesAndNewlines), criteria: nil)
            return
        }
        var criteria: [String] = []
        var stray = false
        for line in lines[(index + 1)...] {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }
            if let item = Self.listItem(trimmed), !trimmed.hasPrefix("#") {
                if !item.isEmpty { criteria.append(item) }
            } else {
                stray = true
            }
        }
        self.init(
            intent: lines[..<index].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines),
            criteria: criteria, hasStrayText: stray)
    }

    /// A ticket's intent and criteria as Markdown, for the read-only detail: the criteria under the heading when
    /// there are any.
    static func compose(intent: String, criteria: [String]) -> String {
        guard !criteria.isEmpty else { return intent }
        let items = criteria.map { "- " + $0.replacingOccurrences(of: "\n", with: " ") }
        return (intent.isEmpty ? "" : intent + "\n\n") + heading + "\n\n" + items.joined(separator: "\n") + "\n"
    }

    private static func isHeading(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        let hashes = trimmed.prefix { $0 == "#" }.count
        guard (1...6).contains(hashes) else { return false }
        var title = trimmed.dropFirst(hashes).trimmingCharacters(in: .whitespaces).lowercased()
        if title.hasSuffix(":") { title.removeLast() }
        return title == "acceptance criteria"
    }

    /// A list item's text after its marker, "" for an empty item, or nil for any other line.
    private static func listItem(_ line: String) -> String? {
        if line == "-" || line == "*" || line == "+" { return "" }
        for marker in ["- ", "* ", "+ "] where line.hasPrefix(marker) {
            return String(line.dropFirst(marker.count)).trimmingCharacters(in: .whitespaces)
        }
        let digits = line.prefix { $0.isASCII && $0.isNumber }
        let rest = line.dropFirst(digits.count)
        if !digits.isEmpty, rest.hasPrefix(". ") || rest.hasPrefix(") ") {
            return String(rest.dropFirst(2)).trimmingCharacters(in: .whitespaces)
        }
        return nil
    }
}

/// Luuna tickets as popup documents, each tied to the project it was opened in.
///
/// A new ticket's text is its intent above an acceptance-criteria list; its first ⌘S runs `lu create-ticket` with
/// the document's one idempotency key. An existing ticket's text is its intent only, and ⌘S runs `lu edit-ticket`
/// with the title and intent at the revision last read or saved; acceptance criteria are never edited from the app.
/// A conflict changes nothing. Every save reads the board again from the runtime (`LuunaWorkStore`).
@MainActor
enum QuickPanelTicketDocuments {
    /// The header of a saved ticket: its ID and the revision the next save is checked against.
    static func location(_ ticketID: String, revision: Int) -> String { "\(ticketID) · revision \(revision)" }

    static let newTicketText = "\n\n\(QuickPanelTicketText.heading)\n\n- "

    /// n on the Board: an empty ticket for `projectName` (shown) in `binding`'s project.
    static func newTicket(
        projectName: String, binding: LuunaProjectBinding, store: LuunaWorkStore,
        key: String = UUID().uuidString.lowercased()
    ) -> QuickPanelNoteDocument {
        let state = TicketSaveState(binding: binding, key: key, ticket: nil, intent: "")
        return QuickPanelNoteDocument(
            kind: .ticket, title: "", titleIsEditable: true, titlePlaceholder: "Ticket title",
            location: "New ticket in \(projectName)", text: newTicketText, initialCursor: 0, isNew: true,
            save: { await save($0, state: state, store: store) })
    }

    /// e on a card or in the detail: `ticket` as just read in `binding`'s project; its title and intent.
    static func editTicket(_ ticket: LuunaTicketRecord, binding: LuunaProjectBinding, store: LuunaWorkStore)
        -> QuickPanelNoteDocument
    {
        let intent = ticket.intent ?? ""
        let state = TicketSaveState(binding: binding, key: nil, ticket: (ticket.id, ticket.revision), intent: intent)
        return QuickPanelNoteDocument(
            kind: .ticket, title: ticket.title, titleIsEditable: true, titlePlaceholder: "Ticket title",
            location: location(ticket.id, revision: ticket.revision), text: intent, initialCursor: intent.utf16.count,
            save: { await save($0, state: state, store: store) })
    }

    /// What a document's saves need between them: its project, the idempotency key of a new ticket, the ID and
    /// revision once it exists, the intent last loaded or saved, and the criteria a new ticket was created with.
    @MainActor
    private final class TicketSaveState {
        /// The project the document was opened in; its saves never follow the Board to another project.
        let binding: LuunaProjectBinding
        /// Set for a new-ticket document, whose text also holds its acceptance criteria.
        let key: String?
        var ticket: (id: String, revision: Int)?
        var intent: String
        var createdCriteria: [String]?

        init(binding: LuunaProjectBinding, key: String?, ticket: (id: String, revision: Int)?, intent: String) {
            self.binding = binding
            self.key = key
            self.ticket = ticket
            self.intent = intent
        }
    }

    /// The one write a save sends: the create of a new ticket, or an edit of its title and intent once it exists.
    private enum TicketRequest {
        case create(LuunaTicketDraft, key: String)
        case edit(String, LuunaTicketEdit, revision: Int)

        /// The intent this request leaves in Luuna, nil when it keeps the runtime's.
        var intent: String? {
            switch self {
            case .create(let draft, _): return draft.intent
            case .edit(_, let edit, _): return edit.intent
            }
        }
    }

    private static func save(
        _ snapshot: QuickPanelNoteDocument.Snapshot, state: TicketSaveState, store: LuunaWorkStore
    ) async -> QuickPanelNoteDocument.SaveOutcome {
        if snapshot.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return .failed("A ticket needs a title.")
        }
        let request: TicketRequest
        switch Self.request(snapshot, state: state) {
        case .success(let value): request = value
        case .failure(let failure): return outcome(failure, store: store)
        }
        let result: Result<LuunaTicketRecord, LuunaWriteFailure>
        switch request {
        case .create(let draft, let key):
            result = await store.createTicket(draft, key: key, in: state.binding)
            if case .success = result { state.createdCriteria = draft.criteria }
        case .edit(let ticketID, let edit, let revision):
            result = await store.editTicket(ticketID, edit, revision: revision, in: state.binding)
        }
        switch result {
        case .success(let record):
            state.ticket = (record.id, record.revision)
            state.intent = request.intent ?? state.intent
            return .saved(location: location(record.id, revision: record.revision))
        case .failure(let failure):
            return outcome(failure, store: store)
        }
    }

    /// What `snapshot` sends: for a new-ticket document its intent and criteria are read from the text first.
    private static func request(_ snapshot: QuickPanelNoteDocument.Snapshot, state: TicketSaveState)
        -> Result<TicketRequest, LuunaWriteFailure>
    {
        var intent = snapshot.text
        var criteria: [String] = []
        if state.key != nil {
            switch newTicketFields(snapshot.text, created: state.createdCriteria) {
            case .success(let fields): (intent, criteria) = (fields.intent, fields.criteria)
            case .failure(let failure): return .failure(failure)
            }
        }
        if let ticket = state.ticket {
            return editIntent(intent, loaded: state.intent).map {
                .edit(ticket.id, LuunaTicketEdit(title: snapshot.title, intent: $0), revision: ticket.revision)
            }
        }
        guard let key = state.key else { return .failure(.invalidInput("This ticket cannot be saved.")) }
        return .success(.create(LuunaTicketDraft(title: snapshot.title, intent: intent, criteria: criteria), key: key))
    }

    /// A new-ticket document's intent and criteria. Before the create both are required; afterwards the criteria
    /// must stay as created, because an edit sends only the title and intent.
    static func newTicketFields(_ text: String, created: [String]?)
        -> Result<(intent: String, criteria: [String]), LuunaWriteFailure>
    {
        let parsed = QuickPanelTicketText(parsing: text)
        let heading = QuickPanelTicketText.heading
        guard !parsed.hasStrayText else {
            return .failure(.invalidInput("Only list items belong under \(heading); move other text above it."))
        }
        guard !parsed.intent.isEmpty else { return .failure(.invalidInput("Write what should change and why.")) }
        let criteria = parsed.criteria ?? []
        if let created {
            guard criteria == created else {
                return .failure(
                    .invalidInput(
                        "Acceptance criteria stay as created; change only the title and the text above \(heading)."))
            }
        } else if criteria.isEmpty {
            return .failure(.invalidInput("Add at least one acceptance criterion under \(heading)."))
        }
        return .success((parsed.intent, criteria))
    }

    /// An edit's intent: the whole text, trimmed. An intent Luuna holds cannot be emptied; a ticket that never had
    /// one keeps none (nil leaves `--intent` out).
    static func editIntent(_ text: String, loaded: String) -> Result<String?, LuunaWriteFailure> {
        let intent = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard intent.isEmpty else { return .success(intent) }
        return loaded.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? .success(nil) : .failure(.invalidInput("Luuna cannot empty a ticket's intent."))
    }

    private static func outcome(_ failure: LuunaWriteFailure, store: LuunaWorkStore)
        -> QuickPanelNoteDocument.SaveOutcome
    {
        let message = failure.message(origin: store.observedProjectBinding?.origin ?? .standard)
        return failure == .conflict ? .conflict(message) : .failed(message)
    }
}
