import DailyCore
import Foundation

extension LuunaWorkStore {
    /// One project's tickets (`lu tickets <project> --json`) on the store's current connection, without touching
    /// the store's own observations. Read-only. Throws `.unauthorized` when no token is saved.
    func readTickets(projectID: String) async throws -> [LuunaTicketRecord] {
        guard let connection = currentConnection else { throw LuunaReadFailure.unauthorized }
        return try await ticketReader.tickets(projectID, connection)
    }

    /// One ticket of `binding`'s project (the observed one when nil), read now (`lu show-ticket <id> --json`) without
    /// touching the open detail: the title, intent and revision an edit or a close starts from. A record of another
    /// ticket or project is refused. The caller drops it when the observed project changed during the read.
    func readTicket(_ ticketID: String, in binding: LuunaProjectBinding? = nil) async throws -> LuunaTicketRecord {
        guard let connection = currentConnection else { throw LuunaReadFailure.unauthorized }
        guard let binding = binding ?? observedProjectBinding else { throw LuunaReadFailure.unavailable(.notChecked) }
        guard binding.origin == connection.origin else { throw LuunaReadFailure.unavailable(.otherAuthority) }
        let record = try await ticketReader.showTicket(ticketID, connection)
        guard record.id == ticketID, record.projectID == binding.projectID else { throw LuunaReadFailure.undecodable }
        return record
    }

    // MARK: Board ticket changes (approved 2026-12-05)

    /// Whether this store can send ticket changes at all.
    var canWriteTickets: Bool { ticketWriter != nil }

    /// `lu create-ticket` in `binding`'s project (the observed one when nil). One `key` per new-ticket document, so a
    /// retried save returns the ticket the first one created instead of a second ticket.
    func createTicket(_ draft: LuunaTicketDraft, key: String, in binding: LuunaProjectBinding? = nil) async
        -> Result<LuunaTicketRecord, LuunaWriteFailure>
    {
        await writeTicket(nil, in: binding) { writer, connection, projectID in
            try await writer.createTicket(draft, projectID: projectID, key: key, connection)
        }
    }

    /// `lu edit-ticket` (title and description only) at the revision the editor was opened from.
    func editTicket(
        _ ticketID: String, _ edit: LuunaTicketEdit, revision: Int, in binding: LuunaProjectBinding? = nil
    ) async -> Result<LuunaTicketRecord, LuunaWriteFailure> {
        await writeTicket(ticketID, in: binding) { writer, connection, _ in
            try await writer.editTicket(ticketID, edit, revision: revision, connection)
        }
    }

    /// `lu close-ticket` at the revision that was confirmed.
    func closeTicket(
        _ ticketID: String, revision: Int, reason: String? = nil, in binding: LuunaProjectBinding? = nil
    ) async -> Result<LuunaTicketRecord, LuunaWriteFailure> {
        await writeTicket(ticketID, in: binding) { writer, connection, _ in
            try await writer.closeTicket(ticketID, reason: reason, revision: revision, connection)
        }
    }

    /// `lu reopen-ticket` at the revision that was confirmed.
    func reopenTicket(
        _ ticketID: String, revision: Int, reason: String? = nil, in binding: LuunaProjectBinding? = nil
    ) async -> Result<LuunaTicketRecord, LuunaWriteFailure> {
        await writeTicket(ticketID, in: binding) { writer, connection, _ in
            try await writer.reopenTicket(ticketID, reason: reason, revision: revision, connection)
        }
    }

    /// Runs one write on the current connection for `binding`'s project (the one a document or question was made
    /// for, so switching the Board's project never redirects it), then reads the board, tickets and open detail again
    /// from the runtime whatever the answer (unless nothing was sent). The UI is never patched from the request.
    private func writeTicket(
        _ ticketID: String?, in binding: LuunaProjectBinding?,
        _ operation: (any LuunaTicketWriting, LuunaConnection, String) async throws -> LuunaTicketRecord
    ) async -> Result<LuunaTicketRecord, LuunaWriteFailure> {
        guard let writer = ticketWriter else { return .failure(.unsupported) }
        guard let connection = currentConnection else { return .failure(.unauthorized) }
        guard let binding = binding ?? observedProjectBinding else {
            return .failure(.invalidInput("Choose a Luuna project first."))
        }
        guard binding.origin == connection.origin else {
            return .failure(.invalidInput("Luuna is now connected to another runtime; nothing was sent."))
        }
        let projectID = binding.projectID
        let result: Result<LuunaTicketRecord, LuunaWriteFailure>
        do {
            let record = try await operation(writer, connection, projectID)
            let matchesRequest = record.projectID == projectID && (ticketID == nil || record.id == ticketID)
            result = matchesRequest ? .success(record) : .failure(.invalidResponse)
        } catch let failure as LuunaWriteFailure {
            result = .failure(failure)
        } catch is CancellationError {
            result = .failure(.interrupted)
        } catch {
            result = .failure(.unavailable(.cannotConnect))
        }
        if case .failure(.invalidInput) = result { return result }
        await refreshAfterWrite(ticketID: (try? result.get())?.id ?? ticketID)
        return result
    }
}
