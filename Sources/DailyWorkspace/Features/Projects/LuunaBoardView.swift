import DailyCore
import SwiftUI

/// Projects › Board: the runtime's kanban (`lu board --project <id> --json`) as lanes in the runtime's order, each
/// card with its title, short ticket id, the ticket's native status (from `lu tickets`), its native priority and
/// labels when Luuna supplies them, and an agent run's state when one is attached. A run state is never the
/// ticket's status, and a card never moves here: placement is the runtime's. Selecting a card shows the ticket's
/// native detail beside the board. Read-only.
struct LuunaBoardView: View {
    @EnvironmentObject private var luuna: LuunaStore
    @EnvironmentObject private var luunaWork: LuunaWorkStore

    static let laneWidth: CGFloat = 264

    var body: some View {
        if let board = luunaWork.board.value {
            VStack(spacing: 0) {
                if let note = board.note, !note.isEmpty {
                    Text(verbatim: note)
                        .textRole(.bodySmall, lineBox: false)
                        .foregroundStyle(Theme.inkMuted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, Space.s4)
                        .padding(.top, Space.s3)
                }
                if luunaWork.selectedTicketID != nil {
                    TabDetailSplit(sideWidth: 360) {
                        lanes(board)
                    } side: {
                        detail
                    }
                } else {
                    lanes(board)
                }
                Divider()
                LuunaTabFooter(name: "Board", observation: luunaWork.board)
            }
        } else {
            LuunaTabState(
                name: "Board", observation: luunaWork.board, emptyTitle: "The board has no cards",
                emptyDescription: "Luuna returned an empty board for this project.",
                symbol: "rectangle.split.3x1")
        }
    }

    private func lanes(_ board: LuunaBoard) -> some View {
        ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: Space.s3) {
                ForEach(Array(board.columns.enumerated()), id: \.element.column.id) { index, lane in
                    LuunaBoardLaneView(lane: lane, tickets: ticketsByID, wash: Wash.ordered(index))
                }
            }
            .padding(Space.s4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var ticketsByID: [String: LuunaTicketRecord] {
        Dictionary((luunaWork.tickets.value ?? []).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    private var detail: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.s3) {
                HStack(alignment: .firstTextBaseline) {
                    // The ticket's own title leads its detail; "Ticket" until the list names it.
                    Text(verbatim: luunaWork.selectedTicketID.flatMap { ticketsByID[$0]?.title } ?? "Ticket")
                        .textRole(.sectionTitle, lineBox: false)
                        .foregroundStyle(Theme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: Space.s2)
                    RowIconButton(symbol: "xmark", label: "Close the ticket detail") {
                        luunaWork.selectTicket(nil)
                    }
                }
                if let id = luunaWork.selectedTicketID {
                    LuunaTicketDetail(ticketID: id)
                }
            }
            .padding(Space.s4)
        }
    }
}

/// One lane: a Playroom card on its own wash (left to right, so neighbouring stages never share a colour) with
/// its title, card count and description (tooltip), then its white cards, scrolling on their own. The colour marks
/// the lane's place, never a status.
struct LuunaBoardLaneView: View {
    let lane: LuunaBoardLane
    let tickets: [String: LuunaTicketRecord]
    var wash: Wash = .lilac

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s2) {
            header
            if lane.cards.isEmpty {
                Text("No cards")
                    .textRole(.bodySmall, lineBox: false)
                    .foregroundStyle(Theme.inkMuted)
                    .frame(maxWidth: .infinity, minHeight: 56)
                    .surface(Theme.surfaceRaised.opacity(0.45), edge: Theme.edge.opacity(0.35), radius: Radius.md)
            } else {
                ScrollView(.vertical) {
                    VStack(spacing: Space.s2) {
                        ForEach(Array(lane.cards.enumerated()), id: \.offset) { _, card in
                            LuunaBoardCardView(card: card, ticket: card.ticketID.flatMap { tickets[$0] })
                        }
                    }
                    .padding(.bottom, Space.s1)
                }
                .scrollIndicators(.automatic)
            }
        }
        .padding(Space.s2)
        .frame(width: LuunaBoardView.laneWidth, alignment: .top)
        .frame(maxHeight: .infinity, alignment: .top)
        .cardSurface(fill: wash.color, shadow: Metrics.shadowOffsetSmall)
        .padding(.trailing, Metrics.shadowOffsetSmall)
        .padding(.bottom, Metrics.shadowOffsetSmall)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(verbatim: "\(lane.column.title), \(Self.count(lane.cards.count))"))
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.s2) {
            Text(verbatim: lane.column.title)
                .textRole(.sectionTitle, lineBox: false)
                .foregroundStyle(Theme.ink)
                .lineLimit(1)
            Text(verbatim: "\(lane.cards.count)")
                .textRole(.caption, lineBox: false)
                .foregroundStyle(Theme.inkMuted)
                .monospacedDigit()
                .padding(.horizontal, Space.s1Half)
                .surface(Theme.surfaceRaised, edge: Theme.edge, radius: Radius.full)
            Spacer(minLength: 0)
            if let description = lane.column.description {
                Image(systemName: "info.circle")
                    .iconRole(.caption)
                    .foregroundStyle(Theme.inkMuted)
                    .help(description)
                    .accessibilityLabel(Text(verbatim: description))
            }
        }
        .padding(.horizontal, Space.s1)
        .padding(.top, Space.s1)
        .help("Column ID: \(lane.column.id)")
        .accessibilityAddTraits(.isHeader)
    }

    static func count(_ cards: Int) -> String { cards == 1 ? "1 card" : "\(cards) cards" }
}

/// One card. Selecting a card with a ticket shows the ticket's native detail beside the board.
struct LuunaBoardCardView: View {
    let card: LuunaBoardCard
    let ticket: LuunaTicketRecord?

    @EnvironmentObject private var luunaWork: LuunaWorkStore
    @State private var hovered = false

    private var selected: Bool { card.ticketID != nil && card.ticketID == luunaWork.selectedTicketID }

    var body: some View {
        Button {
            guard let id = card.ticketID else { return }
            luunaWork.selectTicket(selected ? nil : id)
        } label: {
            VStack(alignment: .leading, spacing: Space.s2) {
                Text(verbatim: card.title)
                    .textRole(.body, lineBox: false)
                    .foregroundStyle(Theme.ink)
                    .multilineTextAlignment(.leading)
                    .lineLimit(4)
                    .fixedSize(horizontal: false, vertical: true)
                ChipFlow(spacing: Space.s1Half) {
                    if let id = card.ticketID { ShortId(id, kind: "ticket id") }
                    if card.kind.rawValue != "ticket" { Tag(card.kind.rawValue) }
                    if let status = ticket?.status {
                        StatusBadge(status.rawValue, tone: LuunaStatusWords.tone(forNative: status))
                            .accessibilityLabel(Text(verbatim: "Ticket status \(status.rawValue)"))
                    }
                    if let priority = ticket?.nativePriority { Tag("Priority \(priority)") }
                    ForEach(ticket?.nativeLabels ?? [], id: \.self) { Tag($0) }
                }
                if let state = card.state {
                    HStack(spacing: Space.s1) {
                        Image(systemName: "gearshape.2").iconRole(.caption).foregroundStyle(Theme.inkMuted)
                        Text("Agent run").textRole(.caption, lineBox: false).foregroundStyle(Theme.inkMuted)
                            .fixedSize()
                        StatusBadge(state.rawValue, tone: LuunaStatusWords.tone(forNative: state))
                        if let run = card.runID { ShortId(run, kind: "agent run id") }
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(Space.s3)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                PlaygroundCardShape(
                    radius: Radius.md, fill: Theme.surfaceRaised, edge: selected ? Theme.accent : Theme.edge,
                    shadow: hovered || selected ? Metrics.sidebarRowShadow : Metrics.shadowOffsetSmall)
            }
            .padding(.trailing, Metrics.sidebarRowShadow)
            .padding(.bottom, Metrics.sidebarRowShadow)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .disabled(card.ticketID == nil)
        .help(card.ticketID.map { "Show ticket \($0)" } ?? card.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
