import DailyCore
import Foundation

extension LuunaWorkStore {
    /// One project's tickets (`lu tickets <project> --json`) on the store's current connection, without touching
    /// the store's own observations. Read-only. Throws `.unauthorized` when no token is saved.
    func readTickets(projectID: String) async throws -> [LuunaTicketRecord] {
        guard let connection = currentConnection else { throw LuunaReadFailure.unauthorized }
        return try await ticketReader.tickets(projectID, connection)
    }
}
