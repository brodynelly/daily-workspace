import DailyCore
import Foundation

/// The ticket a Board key acts on, as the Board last read it.
private struct BoardTicket {
    let id: String
    let revision: Int?
    let status: LuunaNativeValue?

    var isClosed: Bool { status?.rawValue == "closed" }
}

/// Board ticket changes, approved by the owner on 2026-12-05 (every other Luuna app write stays declined): n opens a
/// new ticket and e the selected one in the popup editor, whose ⌘S runs `lu create-ticket` or `lu edit-ticket`; x and
/// o ask, then y runs `lu close-ticket` or `lu reopen-ticket` at the revision the Board read. The Board shows a change
/// only after `LuunaWorkStore` has read the runtime again.
extension QuickPanelController {
    static let boardChangeKeys: [Character: @MainActor (QuickPanelController) -> Void] = [
        "n": { $0.newBoardTicket() },
        "e": { $0.editBoardTicket() },
        "x": { $0.askBoardChange(.close) },
        "o": { $0.askBoardChange(.reopen) },
    ]

    /// Why the ticket keys cannot change Luuna now, or nil when they can. The Board then stays read-only and says so.
    var boardReadOnlyReason: String? {
        guard let model else { return "the app is not ready" }
        let work = model.luunaWork
        guard work.canWriteTickets else { return "this build cannot send ticket changes" }
        guard work.observedProjectBinding != nil else { return "choose a Luuna project" }
        guard model.luuna.isConnected else {
            return LuunaStatusWords.describe(model.luuna.connectionState, origin: model.luuna.origin).text
        }
        guard work.board.state.isSuccess else {
            return LuunaStatusWords.describe(work.board.state, origin: model.luuna.origin).text
        }
        return nil
    }

    /// The ticket keys' hints: none while read-only; e and x, or e and o for a closed ticket, once one is selected.
    var boardChangeHints: [(String, String)] {
        guard boardReadOnlyReason == nil else { return [] }
        guard let ticket = boardTicket else { return [("n", "New ticket")] }
        return [
            ("n", "New ticket"), ("e", "Edit ticket"), ticket.isClosed ? ("o", "Reopen ticket") : ("x", "Close ticket"),
        ]
    }

    /// Whether the selected ticket (open detail or card) is closed in Luuna, for the detail's buttons.
    var boardTicketIsClosed: Bool { boardTicket?.isClosed ?? false }

    /// The open detail's ticket, else the selected card's, with the revision and native status the Board read.
    private var boardTicket: BoardTicket? {
        guard let work = model?.luunaWork else { return nil }
        if board.showsDetail {
            guard let id = work.selectedTicketID else { return nil }
            let record = work.selectedTicket.value.flatMap { $0.id == id ? $0 : nil }
            return BoardTicket(id: id, revision: record?.revision, status: record?.status)
        }
        guard let value = currentBoard, let card = board.cursor.selectedCard(in: value), let id = card.ticketID else {
            return nil
        }
        let record = work.tickets.value?.first { $0.id == id }
        let cardStatus = card.rawFields["status"]?.stringValue.map(LuunaNativeValue.init(rawValue:))
        return BoardTicket(
            id: id, revision: card.ticketRevision ?? record?.revision, status: record?.status ?? cardStatus)
    }

    /// n: a new ticket in the Board's project, in the popup editor.
    func newBoardTicket() {
        guard let binding = writableBinding(), let model else { return }
        board.invalidatePresentation()
        let name = model.luuna.projects.value?.first { $0.id == binding.projectID }?.name ?? binding.projectID
        board.present(QuickPanelTicketDocuments.newTicket(projectName: name, binding: binding, store: model.luunaWork))
    }

    /// e: the selected ticket as `lu show-ticket` returns it now, in the popup editor at that revision. The project
    /// is fixed before the read; if the Board switches project meanwhile ([ or ]), the answer is dropped.
    func editBoardTicket() {
        guard let binding = writableBinding(), let model else { return }
        guard let ticket = boardTicket else {
            board.notice = "Select a ticket card to edit."
            return
        }
        let work = model.luunaWork
        let origin = model.luuna.origin
        let generation = board.presentationGeneration
        let started = board.run { [weak self] in
            do {
                let record = try await work.readTicket(ticket.id, in: binding)
                guard let self, presentsTicket(ticket.id, in: binding, generation: generation) else { return }
                board.present(QuickPanelTicketDocuments.editTicket(record, binding: binding, store: work))
            } catch {
                guard let self, presentsTicket(ticket.id, in: binding, generation: generation) else { return }
                board.notice = QuickPanelController.unreadNotice(ticket.id, error, origin: origin)
            }
        }
        if !started { board.notice = Self.busyNotice }
    }

    /// x or o: asks "Close <id>? y to confirm, esc to cancel" at the revision the Board read (read first when the
    /// card has none, and dropped if the Board switches project during that read). Reopen is offered only for a
    /// ticket Luuna says is closed.
    func askBoardChange(_ change: QuickPanelBoardConfirmation.Change) {
        guard let binding = writableBinding(), let model else { return }
        guard let ticket = boardTicket else {
            board.notice = "Select a ticket card to \(change.verb.lowercased())."
            return
        }
        if let refusal = Self.refusal(change, ticketID: ticket.id, status: ticket.status) {
            board.notice = refusal
            return
        }
        if let revision = ticket.revision {
            board.confirmation = QuickPanelBoardConfirmation(
                change: change, ticketID: ticket.id, revision: revision, binding: binding)
            return
        }
        let work = model.luunaWork
        let origin = model.luuna.origin
        let generation = board.presentationGeneration
        let started = board.run { [weak self] in
            do {
                let record = try await work.readTicket(ticket.id, in: binding)
                guard let self, presentsTicket(ticket.id, in: binding, generation: generation) else { return }
                if let refusal = QuickPanelController.refusal(change, ticketID: record.id, status: record.status) {
                    board.notice = refusal
                } else {
                    board.confirmation = QuickPanelBoardConfirmation(
                        change: change, ticketID: record.id, revision: record.revision, binding: binding)
                }
            } catch {
                guard let self, presentsTicket(ticket.id, in: binding, generation: generation) else { return }
                board.notice = QuickPanelController.unreadNotice(ticket.id, error, origin: origin)
            }
        }
        if !started { board.notice = Self.busyNotice }
    }

    private func presentsTicket(_ ticketID: String, in binding: LuunaProjectBinding, generation: Int) -> Bool {
        presentsBoard(in: binding, generation: generation) && boardTicket?.id == ticketID
    }

    private func presentsBoard(in binding: LuunaProjectBinding, generation: Int) -> Bool {
        boardActive && board.presentationGeneration == generation
            && model?.luunaWork.observedProjectBinding == binding
    }

    /// y: runs the confirmed close or reopen, then shows the runtime's answer once the Board has been read again.
    func confirmBoardChange() {
        guard let confirmation = board.confirmation else { return }
        board.confirmation = nil
        guard writableBinding() == confirmation.binding, boardTicket?.id == confirmation.ticketID, let model else {
            return
        }
        let work = model.luunaWork
        let origin = model.luuna.origin
        let generation = board.presentationGeneration
        let started = board.run { [weak self] in
            let result =
                confirmation.change == .close
                ? await work.closeTicket(
                    confirmation.ticketID, revision: confirmation.revision, in: confirmation.binding)
                : await work.reopenTicket(
                    confirmation.ticketID, revision: confirmation.revision, in: confirmation.binding)
            guard let self, presentsBoard(in: confirmation.binding, generation: generation) else { return }
            switch result {
            case .success(let record):
                showToast("\(confirmation.change.done) \(record.id) (revision \(record.revision))")
            case .failure(let failure):
                board.notice = QuickPanelController.changeFailureNotice(confirmation, failure, origin: origin)
            }
            if let value = currentBoard { board.cursor.clamp(to: value) }
        }
        if !started { board.notice = Self.busyNotice }
    }

    /// The observed project when the Board can write; otherwise says why on the Board and returns nil.
    private func writableBinding() -> LuunaProjectBinding? {
        if let reason = boardReadOnlyReason {
            board.notice = "Read-only: \(reason)."
            return nil
        }
        return model?.luunaWork.observedProjectBinding
    }

    /// A close or reopen that failed. When Luuna may have applied it anyway (timed out, interrupted, an answer that
    /// was not this ticket), it says so: the Board has already been read again, so it shows where the ticket stands.
    static func changeFailureNotice(
        _ confirmation: QuickPanelBoardConfirmation, _ failure: LuunaWriteFailure, origin: LuunaOrigin
    ) -> String {
        let id = confirmation.ticketID
        if failure.outcomeIsUnknown {
            return "\(confirmation.change.verb) \(id) may have gone through: Luuna did not confirm it. "
                + "The board has been read again; check \(id) there."
        }
        return "\(confirmation.change.verb) \(id) did not go through. \(failure.message(origin: origin))."
    }

    private static let busyNotice = "A ticket change is still running; try again when it finishes."

    private static func refusal(
        _ change: QuickPanelBoardConfirmation.Change, ticketID: String, status: LuunaNativeValue?
    )
        -> String?
    {
        let closed = status?.rawValue == "closed"
        if change == .reopen, !closed {
            return "Only a closed ticket can be reopened; \(ticketID) is \(status?.rawValue ?? "not closed")."
        }
        if change == .close, closed { return "\(ticketID) is already closed." }
        return nil
    }

    private static func unreadNotice(_ ticketID: String, _ error: Error, origin: LuunaOrigin) -> String {
        let state = (error as? LuunaReadFailure)?.state ?? .unavailable(.cannotConnect)
        return "\(ticketID) could not be read: \(LuunaStatusWords.describe(state, origin: origin).text)."
    }
}
