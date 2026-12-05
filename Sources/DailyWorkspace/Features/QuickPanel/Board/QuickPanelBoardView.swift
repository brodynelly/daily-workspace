import AppKit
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private typealias Ink = QuickPanelPascalSkin.Ink

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            if let value = controller.currentBoard {
                if value.columns.isEmpty && !controller.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text("No matching cards").foregroundStyle(Ink.empty)
                }
                GeometryReader { geometry in
                    let detailWidth = board.showsDetail ? max(260, geometry.size.width * 0.38) : 0
                    HStack(alignment: .top, spacing: 12) {
                        lanes(
                            value,
                            width: Self.laneWidth(
                                available: geometry.size.width - detailWidth - (board.showsDetail ? 12 : 0),
                                lanes: value.columns.count))
                        if board.showsDetail {
                            QuickPanelFrameBox(title: "Ticket", trailing: work.selectedTicketID ?? "", active: true) {
                                detail
                            }
                            .frame(width: detailWidth)
                            .transition(
                                reduceMotion ? .identity : .opacity.combined(with: .move(edge: .trailing)))
                        }
                    }
                    .animation(reduceMotion ? nil : PascalMetrics.motion, value: board.showsDetail)
                }
            } else {
                Text(Self.unreadText(work.board.state, origin: luuna.origin, project: projectName))
                    .panelFont(13.5)
                    .foregroundStyle(
                        projectName == nil || work.board.state == .unavailable(.notChecked) ? Ink.empty : Ink.coral
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .panelFont(12)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Luuna board")
    }

    private var projectName: String? {
        guard let id = projects.selectedLuuna?.projectID else { return nil }
        return luuna.projects.value?.first { $0.id == id }?.name ?? id
    }

    private var header: some View {
        HStack(spacing: 10) {
            Text(projectName ?? "No Luuna project")
                .panelFont(14, weight: .semibold)
                .foregroundStyle(Ink.title)
            if let id = projects.selectedLuuna?.projectID {
                QuickPanelBadgePill(text: id)
            }
            Spacer(minLength: 8)
            Text(Self.observedText(work.board, origin: luuna.origin))
                .panelFont(11.5)
                .foregroundStyle(work.board.isShowingRetainedValue ? Ink.notice : Ink.meta)
        }
        .lineLimit(1)
        .truncationMode(.middle)
    }

    /// Lanes share the room so whole lanes show (at least 200 pt each); the rest scroll into view with the cursor.
    static func laneWidth(available: CGFloat, lanes: Int) -> CGFloat {
        let fitting = max(1, min(lanes, Int((available + 10) / 210)))
        return max(200, (available - CGFloat(fitting - 1) * 10) / CGFloat(fitting))
    }

    private func lanes(_ value: QuickPanelBoardResults, width: CGFloat) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 10) {
                    ForEach(Array(value.columns.enumerated()), id: \.offset) { index, lane in
                        QuickPanelFrameBox(
                            title: lane.column.title, trailing: "\(lane.cards.count)",
                            active: index == board.cursor.lane
                        ) {
                            cards(lane, laneIndex: index)
                        }
                        .frame(width: width)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            if lane.cards.isEmpty {
                                controller.selectBoardCard(lane: index, card: 0, openDetail: false)
                            }
                        }
                        .id(index)
                    }
                }
            }
            .onChange(of: board.cursor.lane) { _, lane in proxy.scrollTo(lane) }
        }
    }

    /// One lane's cards; the cursor's lane scrolls to keep the selected card (j/k, gg/G) in view.
    private func cards(_ lane: QuickPanelBoardResults.Lane, laneIndex: Int) -> some View {
        ScrollViewReader { proxy in
            cardList(lane, laneIndex: laneIndex)
                .onChange(of: board.cursor) { _, cursor in
                    guard cursor.lane == laneIndex else { return }
                    proxy.scrollTo(cursor.card)
                }
        }
    }

    private func cardList(_ lane: QuickPanelBoardResults.Lane, laneIndex: Int) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 6) {
                if lane.cards.isEmpty {
                    Text("No cards")
                        .panelFont(12)
                        .foregroundStyle(Ink.empty)
                }
                ForEach(Array(lane.cards.enumerated()), id: \.offset) { index, card in
                    let selected = laneIndex == board.cursor.lane && index == board.cursor.card
                    QuickPanelBoardCard(
                        card: card,
                        selected: selected,
                        onSelect: { controller.selectBoardCard(lane: laneIndex, card: index, openDetail: false) },
                        onOpen: { controller.selectBoardCard(lane: laneIndex, card: index, openDetail: true) }
                    )
                    .id(index)
                }
            }
        }
    }

    @ViewBuilder private var detail: some View {
        if let ticket = work.selectedTicket.value, ticket.id == work.selectedTicketID {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .top, spacing: 8) {
                        Text(ticket.title)
                            .panelFont(15, weight: .semibold)
                            .foregroundStyle(Ink.title)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        QuickPanelCircleButton(systemName: "xmark", label: "Close detail") {
                            board.showsDetail = false
                        }
                    }
                    HStack(spacing: 8) {
                        if let status = ticket.status {
                            QuickPanelBadgePill(text: status.rawValue, tint: Ink.cyan)
                        }
                        QuickPanelBadgePill(text: "rev \(ticket.revision)")
                    }
                    if let intent = ticket.intent, !intent.isEmpty {
                        Text(intent)
                            .panelFont(12.5)
                            .foregroundStyle(Ink.primary)
                    }
                    if let criteria = ticket.acceptanceCriteria, !criteria.isEmpty {
                        Text("Acceptance criteria")
                            .panelFont(12, weight: .semibold)
                            .foregroundStyle(Ink.inactiveTitle)
                            .padding(.top, 2)
                        ForEach(Array(criteria.enumerated()), id: \.offset) { _, line in
                            HStack(alignment: .top, spacing: 6) {
                                Text("•").panelFont(12).foregroundStyle(Ink.cyan)
                                Text(line).panelFont(12).foregroundStyle(Ink.footer)
                            }
                        }
                    }
                    if let updated = ticket.updatedAt {
                        Text("Updated \(updated)")
                            .panelFont(11)
                            .foregroundStyle(Ink.meta)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
            }
        } else {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Spacer(minLength: 0)
                    QuickPanelCircleButton(systemName: "xmark", label: "Close detail") {
                        board.showsDetail = false
                    }
                }
                Text(Self.unreadText(work.selectedTicket.state, origin: luuna.origin, project: nil, name: "Ticket"))
                    .panelFont(12.5)
                    .foregroundStyle(work.selectedTicket.state == .unavailable(.notChecked) ? Ink.empty : Ink.coral)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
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

@MainActor
private struct QuickPanelBoardCard: View {
    let card: LuunaBoardCard
    let selected: Bool
    let onSelect: () -> Void
    let onOpen: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false
    @State private var lastTapTime: TimeInterval = 0
    private typealias Ink = QuickPanelPascalSkin.Ink

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(card.title)
                .panelFont(12.5, weight: selected ? .medium : .regular)
                .foregroundStyle(selected ? Ink.title : Ink.primary)
                .lineLimit(3)
            HStack(spacing: 6) {
                if let state = card.state {
                    QuickPanelStatusDot(status: state.rawValue)
                    Text("run \(state.rawValue)")
                        .panelFont(11)
                        .foregroundStyle(Ink.cyan)
                }
                Spacer(minLength: 4)
                if let id = card.ticketID {
                    QuickPanelBadgePill(text: id)
                }
            }
            .lineLimit(1)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: PascalMetrics.rowCornerRadius, style: .continuous)
                .fill(selected ? Ink.activePill : (hovered ? Ink.hover.opacity(0.65) : Ink.pane))
        )
        .overlay(
            RoundedRectangle(cornerRadius: PascalMetrics.rowCornerRadius, style: .continuous)
                .strokeBorder(
                    selected ? Ink.activeRule : (hovered ? Ink.idleRule : Ink.subtleRule),
                    lineWidth: 0.5
                )
        )
        .contentShape(RoundedRectangle(cornerRadius: PascalMetrics.rowCornerRadius, style: .continuous))
        .onHover { hovered = $0 }
        .onTapGesture { handleTap() }
        .accessibilityAction { onOpen() }
        .animation(reduceMotion ? nil : PascalMetrics.motion, value: selected)
        .animation(reduceMotion ? nil : PascalMetrics.motion, value: hovered)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func handleTap() {
        let now = ProcessInfo.processInfo.systemUptime
        let clickCount = NSApp.currentEvent?.type == .leftMouseUp ? (NSApp.currentEvent?.clickCount ?? 0) : 0
        if lastTapTime > 0 && (clickCount >= 2 || now - lastTapTime <= NSEvent.doubleClickInterval) {
            lastTapTime = 0
            onOpen()
        } else {
            lastTapTime = now
            onSelect()
        }
    }
}
