import DailyCore
import SwiftUI

/// The Quick Panel Board screen: the selected Luuna project's board (`lu board --project <id> --json`) as lanes in
/// the runtime's order, with the selected ticket's detail beside them. Read-only: cards never move here, and
/// statuses and run states are shown verbatim. A board that cannot be read says why; it is never shown as empty.
@MainActor
struct QuickPanelBoardView: View {
    @ObservedObject var controller: QuickPanelController
    @ObservedObject var board: QuickPanelBoard
    @ObservedObject var work: LuunaWorkStore
    @ObservedObject var luuna: LuunaStore
    @ObservedObject var projects: ProjectsStore
    private typealias Ink = QuickPanelPascalSkin.Ink

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            if let value = work.board.value {
                GeometryReader { geometry in
                    let detailWidth = board.showsDetail ? max(260, geometry.size.width * 0.38) : 0
                    HStack(alignment: .top, spacing: 8) {
                        lanes(
                            value,
                            width: Self.laneWidth(
                                available: geometry.size.width - detailWidth - (board.showsDetail ? 8 : 0),
                                lanes: value.columns.count))
                        if board.showsDetail {
                            QuickPanelFrameBox(title: "Ticket", trailing: work.selectedTicketID ?? "", active: true) {
                                detail
                            }
                            .frame(width: detailWidth)
                        }
                    }
                    .padding(.top, 7)
                }
            } else {
                Text(Self.unreadText(work.board.state, origin: luuna.origin, project: projectName))
                    .foregroundStyle(work.board.state == .unavailable(.notChecked) ? Ink.meta : Ink.coral)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .panelFont(11)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Luuna board")
    }

    private var projectName: String? {
        guard let id = projects.selectedLuuna?.projectID else { return nil }
        return luuna.projects.value?.first { $0.id == id }?.name ?? id
    }

    private var header: some View {
        HStack(spacing: 10) {
            Text(projectName ?? "No Luuna project").foregroundStyle(Ink.title)
            if let id = projects.selectedLuuna?.projectID { Text(id).foregroundStyle(Ink.meta) }
            Spacer(minLength: 8)
            Text(Self.observedText(work.board, origin: luuna.origin))
                .foregroundStyle(work.board.isShowingRetainedValue ? Ink.notice : Ink.meta)
        }
        .lineLimit(1)
        .truncationMode(.middle)
    }

    /// Lanes share the room so whole lanes show (at least 200 pt each); the rest scroll into view with the cursor.
    static func laneWidth(available: CGFloat, lanes: Int) -> CGFloat {
        let fitting = max(1, min(lanes, Int((available + 8) / 208)))
        return max(200, (available - CGFloat(fitting - 1) * 8) / CGFloat(fitting))
    }

    private func lanes(_ value: LuunaBoard, width: CGFloat) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 8) {
                    ForEach(Array(value.columns.enumerated()), id: \.offset) { index, lane in
                        QuickPanelFrameBox(
                            title: lane.column.title, trailing: "\(lane.cards.count)",
                            active: index == board.cursor.lane
                        ) {
                            cards(lane, laneIndex: index)
                        }
                        .frame(width: width)
                        .id(index)
                    }
                }
                .padding(.top, 7)
            }
            .onChange(of: board.cursor.lane) { _, lane in proxy.scrollTo(lane) }
        }
    }

    /// One lane's cards; the cursor's lane scrolls to keep the selected card (j/k, gg/G) in view.
    private func cards(_ lane: LuunaBoardLane, laneIndex: Int) -> some View {
        ScrollViewReader { proxy in
            cardList(lane, laneIndex: laneIndex)
                .onChange(of: board.cursor) { _, cursor in
                    guard cursor.lane == laneIndex else { return }
                    proxy.scrollTo(cursor.card)
                }
        }
    }

    private func cardList(_ lane: LuunaBoardLane, laneIndex: Int) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 6) {
                if lane.cards.isEmpty { Text("No cards").foregroundStyle(Ink.meta) }
                ForEach(Array(lane.cards.enumerated()), id: \.offset) { index, card in
                    let selected = laneIndex == board.cursor.lane && index == board.cursor.card
                    VStack(alignment: .leading, spacing: 3) {
                        Text(card.title).foregroundStyle(Ink.primary).lineLimit(3)
                        HStack(spacing: 6) {
                            if let id = card.ticketID { Text(id).foregroundStyle(Ink.meta).layoutPriority(-1) }
                            if let state = card.state {
                                Text("run \(state.rawValue)").foregroundStyle(Ink.cyan)
                            }
                        }
                        .lineLimit(1)
                    }
                    .padding(5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(selected ? Ink.selection : Color.clear)
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .id(index)
                }
            }
        }
    }

    @ViewBuilder private var detail: some View {
        if let ticket = work.selectedTicket.value, ticket.id == work.selectedTicketID {
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    Text(ticket.title).foregroundStyle(Ink.title)
                    if let status = ticket.status { Text("Status \(status.rawValue)").foregroundStyle(Ink.cyan) }
                    Text("Revision \(ticket.revision)").foregroundStyle(Ink.meta)
                    if let intent = ticket.intent, !intent.isEmpty { Text(intent).foregroundStyle(Ink.primary) }
                    if let criteria = ticket.acceptanceCriteria, !criteria.isEmpty {
                        Text("Acceptance criteria").foregroundStyle(Ink.gold)
                        ForEach(Array(criteria.enumerated()), id: \.offset) { _, line in
                            Text("· \(line)").foregroundStyle(Ink.primary)
                        }
                    }
                    if let updated = ticket.updatedAt { Text("Updated \(updated)").foregroundStyle(Ink.meta) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
            }
        } else {
            Text(Self.unreadText(work.selectedTicket.state, origin: luuna.origin, project: nil, name: "Ticket"))
                .foregroundStyle(Ink.meta)
        }
    }

    /// Why nothing is shown: never "empty" for a read that did not succeed.
    static func unreadText(
        _ state: LuunaReadState, origin: LuunaOrigin, project: String?, name: String = "Board"
    ) -> String {
        if name == "Board", project == nil { return "Choose a Luuna project with [ or ], or on Projects." }
        if state == .unavailable(.notChecked) { return "Reading the \(name.lowercased())…" }
        return "\(name) could not be read: \(LuunaStatusWords.describe(state, origin: origin).text)."
    }

    /// The header's source line: when the board was read, or that what is shown is stale and why.
    static func observedText(_ observation: LuunaObservation<LuunaBoard>, origin: LuunaOrigin) -> String {
        if observation.isShowingRetainedValue, let last = observation.lastSuccessAt {
            let words = LuunaStatusWords.describe(observation.state, origin: origin).text
            return "Stale, read \(ObservedSource.time(last)); latest read: \(words)"
        }
        if let last = observation.lastSuccessAt { return "Read \(ObservedSource.time(last)) · read-only" }
        return ""
    }
}
