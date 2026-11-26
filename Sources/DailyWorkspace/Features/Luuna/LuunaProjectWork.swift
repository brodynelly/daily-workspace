import DailyCore
import SwiftUI

/// The bound Luuna project's board and tickets, read-only, under the Luuna section of the project detail. Every
/// status and state is the runtime's own text beside a tone and its mark (`LuunaStatusWords.tone(forNative:)`);
/// a run state on a board card is never a ticket's status. Ticket and run IDs are shown whole and copy on click.
/// A ticket opens in place to show its native detail.
struct LuunaProjectWork: View {
    let binding: LuunaProjectBinding

    @EnvironmentObject private var luuna: LuunaStore
    @EnvironmentObject private var luunaWork: LuunaWorkStore

    var body: some View {
        let hasRetainedWork =
            luunaWork.observedProjectBinding == binding
            && (luunaWork.board.value != nil || luunaWork.tickets.value != nil
                || luunaWork.selectedTicket.value != nil)
        if binding.origin != luuna.origin {
            ReasonNote(
                "Board and tickets are unavailable: this project belongs to \(binding.origin), not \(luuna.origin).",
                tone: .attention)
        } else if !luuna.isConnected && !hasRetainedWork {
            ReasonNote(
                "Board and tickets need a connected Luuna runtime. None are available for this connection.",
                tone: .attention)
        } else {
            Panel("Board and tickets", variant: .subpanel) {
                Button("Refresh work") { Task { await luunaWork.refresh() } }
                    .buttonStyle(.workspace(.secondary, size: .small))
                    .disabled(luunaWork.isRefreshing || !luuna.isConnected)
                    .help("Read this project's board and tickets from Luuna again")
            } content: {
                if !luuna.isConnected {
                    ReasonNote(
                        "The Luuna connection check failed. The board and tickets below are from the last good read.",
                        tone: .attention)
                }
                board
                tickets
            }
        }
    }

    // MARK: Board

    @ViewBuilder private var board: some View {
        VStack(alignment: .leading, spacing: Space.s2) {
            subheading("Board")
            if let board = luunaWork.board.value {
                if let note = board.note {
                    Text(verbatim: note).textRole(.bodySmall, lineBox: false).foregroundStyle(Theme.inkBody)
                }
                ForEach(Array(board.columns.enumerated()), id: \.offset) { _, lane in
                    laneView(lane)
                }
            } else if luunaWork.board.state == .empty {
                muted("The board has no cards.")
            } else if luunaWork.board.state == .unavailable(.notChecked) {
                muted("The board has not been read on this connection.")
            }
            note(name: "Board", observation: luunaWork.board)
        }
    }

    private func laneView(_ lane: LuunaBoardLane) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: Space.s2) {
                Text(verbatim: lane.column.title)
                    .textRole(.bodyStrong, lineBox: false)
                    .foregroundStyle(Theme.ink)
                Text(verbatim: "\(lane.cards.count)")
                    .textRole(.caption, lineBox: false)
                    .foregroundStyle(Theme.inkMuted)
                    .monospacedDigit()
                    .accessibilityLabel(lane.cards.count == 1 ? "1 card" : "\(lane.cards.count) cards")
            }
            .help("Column ID: \(lane.column.id)")
            .accessibilityElement(children: .combine)
            .accessibilityValue(Text(verbatim: "Column ID \(lane.column.id)"))
            .padding(.vertical, Space.s1)
            if let description = lane.column.description {
                Text(verbatim: description).textRole(.bodySmall, lineBox: false).foregroundStyle(Theme.inkMuted)
            }
            if lane.cards.isEmpty {
                muted("No cards").padding(.leading, Space.s4).padding(.vertical, Space.s1)
            }
            ForEach(Array(lane.cards.enumerated()), id: \.offset) { index, card in
                if index > 0 { Divider().padding(.leading, Space.s4) }
                cardRow(card).padding(.leading, Space.s4)
            }
        }
    }

    private func cardRow(_ card: LuunaBoardCard) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.s3) {
            VStack(alignment: .leading, spacing: Space.s1) {
                Text(verbatim: card.title)
                    .foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                ChipFlow(spacing: Space.s1Half) {
                    Tag(card.kind.rawValue)
                    if let state = card.state {
                        HStack(spacing: Space.s1) {
                            Text("Agent run").textRole(.caption, lineBox: false).foregroundStyle(Theme.inkMuted)
                            StatusBadge(state.rawValue, tone: LuunaStatusWords.tone(forNative: state))
                        }
                        .accessibilityElement(children: .combine)
                    }
                    if let ticketID = card.ticketID { ShortId(ticketID, kind: "ticket id") }
                    if let runID = card.runID { ShortId(runID, kind: "agent run id") }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let ticketID = card.ticketID {
                Button("Show ticket") { luunaWork.selectTicket(ticketID) }
                    .buttonStyle(.workspace(.text, size: .small))
                    .help("Show ticket \(ticketID) under Tickets")
                    .accessibilityLabel(Text(verbatim: "Show ticket \(ticketID)"))
            }
        }
        .textRole(.body, lineBox: false)
        .padding(.vertical, Space.s2)
    }

    // MARK: Tickets

    @ViewBuilder private var tickets: some View {
        VStack(alignment: .leading, spacing: Space.s2) {
            subheading("Tickets")
            if let tickets = luunaWork.tickets.value {
                if tickets.isEmpty { muted("Luuna returned no tickets for this project.") }
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(tickets.enumerated()), id: \.element.id) { index, ticket in
                        if index > 0 { Divider() }
                        ticketRow(ticket)
                    }
                }
            } else if luunaWork.tickets.state == .empty {
                muted("Luuna returned no tickets for this project.")
            } else if luunaWork.tickets.state == .unavailable(.notChecked) {
                muted("Tickets have not been read on this connection.")
            }
            note(name: "Tickets", observation: luunaWork.tickets)
            if let selectedID = luunaWork.selectedTicketID,
                !(luunaWork.tickets.value ?? []).contains(where: { $0.id == selectedID })
            {
                subheading("Ticket \(selectedID)")
                LuunaTicketDetail(ticketID: selectedID)
            }
        }
    }

    private func ticketRow(_ ticket: LuunaTicketRecord) -> some View {
        DisclosureGroup(isExpanded: expanded(ticket.id)) {
            LuunaTicketDetail(ticketID: ticket.id)
                .padding(.vertical, Space.s2)
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: Space.s3) {
                VStack(alignment: .leading, spacing: Space.s1) {
                    Text(verbatim: ticket.title)
                        .foregroundStyle(Theme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    ShortId(ticket.id, kind: "ticket id")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let status = ticket.status {
                    StatusBadge(status.rawValue, tone: LuunaStatusWords.tone(forNative: status))
                        .accessibilityLabel(Text(verbatim: "Status \(status.rawValue)"))
                } else {
                    Tag("No status from Luuna")
                }
            }
            .textRole(.body, lineBox: false)
            .contentShape(Rectangle())
            .onTapGesture { expanded(ticket.id).wrappedValue.toggle() }
        }
        .padding(.vertical, Space.s1)
    }

    private func expanded(_ ticketID: String) -> Binding<Bool> {
        Binding(
            get: { luunaWork.selectedTicketID == ticketID },
            set: { open in
                if open {
                    luunaWork.selectTicket(ticketID)
                } else if luunaWork.selectedTicketID == ticketID {
                    luunaWork.selectTicket(nil)
                }
            })
    }

    // MARK: Pieces

    private func subheading(_ text: String) -> some View {
        Text(text)
            .textRole(.label, lineBox: false)
            .foregroundStyle(Theme.ink)
            .accessibilityAddTraits(.isHeader)
    }

    private func muted(_ text: String) -> some View {
        Text(text).textRole(.bodySmall, lineBox: false).foregroundStyle(Theme.inkMuted)
    }

    @ViewBuilder private func note<Value>(name: String, observation: LuunaObservation<Value>) -> some View {
        LuunaWorkNote(name: name, observation: observation)
    }
}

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
            LuunaWorkNote(name: "Ticket detail", observation: luunaWork.selectedTicket)
        }
        .task(id: ticketID) {
            if luuna.isConnected { await luunaWork.refreshSelectedTicket() }
        }
    }

    private func facts(_ ticket: LuunaTicketRecord) -> some View {
        VStack(alignment: .leading, spacing: Space.s2) {
            ProjectFact("Ticket ID") { mono(ticket.id) }
            ProjectFact("Project ID") { mono(ticket.projectID) }
            ProjectFact("Revision") { Text(verbatim: "\(ticket.revision)") }
            ProjectFact("Status") {
                if let status = ticket.status {
                    StatusBadge(status.rawValue, tone: LuunaStatusWords.tone(forNative: status))
                } else {
                    Text("Not supplied by Luuna")
                }
            }
            if let source = ticket.source { ProjectFact("Source") { Text(verbatim: source.rawValue) } }
            if let intent = ticket.intent { ProjectFact("Intent") { Text(verbatim: intent) } }
            if let created = ticket.createdAt { ProjectFact("Created") { LuunaTimeText(raw: created) } }
            if let updated = ticket.updatedAt { ProjectFact("Updated") { LuunaTimeText(raw: updated) } }
            ForEach(Array((ticket.repositoryIDs ?? []).enumerated()), id: \.offset) { _, id in
                ProjectFact("Repository ID") { mono(id) }
            }
            if let criteria = ticket.acceptanceCriteria, !criteria.isEmpty {
                ProjectFact("Acceptance criteria") {
                    VStack(alignment: .leading, spacing: Space.s1) {
                        ForEach(Array(criteria.enumerated()), id: \.offset) { _, criterion in
                            HStack(alignment: .firstTextBaseline, spacing: Space.s2) {
                                Text(verbatim: "•").foregroundStyle(Theme.inkMuted).accessibilityHidden(true)
                                Text(verbatim: criterion).fixedSize(horizontal: false, vertical: true)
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
