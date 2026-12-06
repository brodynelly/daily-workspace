import DailyCore
import SwiftUI

/// When a work read was last observed; stale when the connection check has since failed.
struct LuunaWorkNote<Value>: View {
    let name: String
    let observation: LuunaObservation<Value>

    @EnvironmentObject private var luuna: LuunaStore

    var body: some View {
        if !luuna.isConnected, observation.state.isSuccess, let last = observation.lastSuccessAt {
            let words = LuunaStatusWords.describe(luuna.connectionState, origin: luuna.origin)
            ReasonNote(
                "Stale: \(name) as last read at \(ObservedSource.time(last)). Connection check failed: \(words.text).",
                tone: .interrupted)
        } else {
            LuunaObservedNote(name: name, observation: observation, origin: luuna.origin)
        }
    }
}

/// One ticket's native detail, read when it opens (only while connected).
struct LuunaTicketDetail: View {
    let ticketID: String

    @EnvironmentObject private var luuna: LuunaStore
    @EnvironmentObject private var luunaWork: LuunaWorkStore

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s2) {
            if luunaWork.selectedTicketID == ticketID, let ticket = luunaWork.selectedTicket.value,
                ticket.id == ticketID
            {
                facts(ticket)
            } else if luunaWork.selectedTicket.state == .unavailable(.notChecked) {
                Text("Reading ticket \(ticketID)…")
                    .textRole(.bodySmall, lineBox: false)
                    .foregroundStyle(Theme.inkMuted)
            }
            if luunaWork.selectedTicket.state != .unavailable(.notChecked) {
                LuunaWorkNote(name: "Ticket detail", observation: luunaWork.selectedTicket)
            }
        }
        .task(id: ticketID) {
            if luuna.isConnected { await luunaWork.refreshSelectedTicket() }
        }
    }

    private func facts(_ ticket: LuunaTicketRecord) -> some View {
        VStack(alignment: .leading, spacing: Space.s4) {
            VStack(alignment: .leading, spacing: Space.s2) {
                ProjectFact("Ticket ID") { mono(ticket.id) }
                ProjectFact("Project ID") { mono(ticket.projectID) }
                ProjectFact("Revision") { Text(verbatim: "\(ticket.revision)") }
                ProjectFact("Status") {
                    if let status = ticket.status {
                        StatusBadge(status.rawValue, tone: LuunaStatusWords.tone(forNative: status))
                    } else {
                        Text("Not supplied by Luuna")
                            .foregroundStyle(Theme.inkMuted)
                    }
                }
                if let source = ticket.source { ProjectFact("Source") { Text(verbatim: source.rawValue) } }
                if let created = ticket.createdAt { ProjectFact("Created") { LuunaTimeText(raw: created) } }
                if let updated = ticket.updatedAt { ProjectFact("Updated") { LuunaTimeText(raw: updated) } }
                ForEach(Array((ticket.repositoryIDs ?? []).enumerated()), id: \.offset) { _, id in
                    ProjectFact("Repository ID") { mono(id) }
                }
            }
            if let intent = ticket.intent, !intent.isEmpty {
                Hairline()
                DetailBlock("Intent") {
                    Text(verbatim: intent)
                        .textRole(.body, lineBox: false)
                        .foregroundStyle(Theme.inkBody)
                }
            }
            if let criteria = ticket.acceptanceCriteria, !criteria.isEmpty {
                Hairline()
                DetailBlock("Acceptance criteria") {
                    VStack(alignment: .leading, spacing: Space.s1Half) {
                        ForEach(Array(criteria.enumerated()), id: \.offset) { _, criterion in
                            HStack(alignment: .firstTextBaseline, spacing: Space.s2) {
                                Text(verbatim: "•").foregroundStyle(Theme.inkMuted).accessibilityHidden(true)
                                Text(verbatim: criterion)
                                    .foregroundStyle(Theme.inkBody)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
            }
        }
    }

    private func mono(_ value: String) -> some View {
        Text(verbatim: value).font(TextRole.mono.font).textSelection(.enabled)
    }
}
