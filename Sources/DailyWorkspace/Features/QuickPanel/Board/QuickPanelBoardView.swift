import AppKit
import DailyCore
import SwiftUI

/// The Quick Panel Board screen: the selected Luuna project's board (`lu board --project <id> --json`) as lanes in
/// the runtime's order, with the selected ticket's detail beside them. Cards never move here, and statuses and run
/// states are shown verbatim. Tickets are created, edited, closed and reopened only through `lu` (approved
/// 2026-12-05); when that cannot run, the header says the Board is read-only and why. A board that cannot be read
/// says why; it is never shown as empty.
@MainActor
struct QuickPanelBoardView: View {
    @ObservedObject var controller: QuickPanelController
    @ObservedObject var board: QuickPanelBoard
    @ObservedObject var work: LuunaWorkStore
    @ObservedObject var luuna: LuunaStore
    @ObservedObject var projects: ProjectsStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The first lane shown when more lanes exist than fit; it follows the cursor's lane (h/l) and the pager.
    @State private var firstLane = 0
    private typealias Ink = QuickPanelPascalSkin.Ink

    var body: some View {
        GeometryReader { geometry in
            let value = controller.currentBoard
            let detail = board.showsDetail && value != nil
            let detailWidth = detail ? Self.detailWidth(geometry.size.width) : 0
            let layout = LaneLayout(
                available: geometry.size.width - detailWidth - (detail ? 12 : 0),
                count: value?.columns.count ?? 0, cursor: board.cursor.lane, remembered: firstLane)
            VStack(alignment: .leading, spacing: PascalMetrics.edgeInset) {
                header(layout)
                QuickPanelBoardChangeLine(controller: controller, board: board)
                if let value {
                    if value.columns.isEmpty
                        && !controller.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    {
                        Text("No matching cards")
                            .panelText(.body)
                            .foregroundStyle(Ink.secondary)
                    }
                    HStack(alignment: .top, spacing: 12) {
                        lanes(value, layout: layout)
                        if detail {
                            HStack(alignment: .top, spacing: PascalMetrics.edgeInset) {
                                QuickPanelHairline(vertical: true)
                                QuickPanelBoardTicketDetail(
                                    controller: controller, board: board, work: work, luuna: luuna)
                            }
                            .frame(width: detailWidth)
                            .transition(
                                reduceMotion ? .identity : .opacity.combined(with: .move(edge: .trailing)))
                        }
                    }
                    .frame(maxHeight: .infinity, alignment: .top)
                    .animation(reduceMotion ? nil : PascalMetrics.motion, value: board.showsDetail)
                    .onChange(of: board.cursor.lane) { _, lane in
                        firstLane = Self.firstVisibleLane(
                            remembered: firstLane, cursor: lane, visible: layout.visible, count: layout.count)
                    }
                } else {
                    QuickPanelBoardMessage(
                        symbol: "rectangle.split.3x1",
                        text: Self.unreadText(work.board.state, origin: luuna.origin, project: projectName),
                        color: projectName == nil || work.board.state == .unavailable(.notChecked)
                            ? Ink.secondary : Ink.coral
                    )
                }
            }
        }
        .panelText(.callout)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Luuna board")
    }

    /// Which lanes show: as many whole lanes as fit, starting where the cursor's lane stays in view.
    struct LaneLayout {
        let count: Int
        let width: CGFloat
        let visible: Int
        let first: Int

        init(available: CGFloat, count: Int, cursor: Int, remembered: Int) {
            self.count = count
            width = QuickPanelBoardView.laneWidth(available: available, lanes: count)
            visible = QuickPanelBoardView.visibleLanes(available: available, lanes: count)
            first = QuickPanelBoardView.firstVisibleLane(
                remembered: remembered, cursor: cursor, visible: visible, count: count)
        }

        var overflows: Bool { count > visible }
        var shown: Range<Int> { first..<min(count, first + visible) }
    }

    private var projectName: String? {
        guard let id = projects.selectedLuuna?.projectID else { return nil }
        return luuna.projects.value?.first { $0.id == id }?.name ?? id
    }

    /// Native ticket records by ID, for the status, priority and labels on each card (as the main window shows them).
    private var ticketsByID: [String: LuunaTicketRecord] {
        Dictionary((work.tickets.value ?? []).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    private func header(_ layout: LaneLayout) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: PascalMetrics.rowSpacing) {
                Text(projectName ?? "No Luuna project")
                    .panelText(.title)
                    .foregroundStyle(Ink.title)
                    .layoutPriority(1)
                Spacer(minLength: 8)
                if layout.overflows {
                    lanePager(layout)
                }
            }
            HStack(spacing: PascalMetrics.rowSpacing) {
                if let id = projects.selectedLuuna?.projectID {
                    Text(verbatim: id)
                        .panelText(.codeSmall)
                        .foregroundStyle(Ink.tertiary)
                }
                Text(Self.observedText(work.board, origin: luuna.origin, readOnly: controller.boardReadOnlyReason))
                    .panelText(.callout)
                    .foregroundStyle(work.board.isShowingRetainedValue ? Ink.gold : Ink.tertiary)
            }
        }
        .lineLimit(1).truncationMode(.middle)
    }

    /// The ticket detail's share of the row beside the lanes.
    static func detailWidth(_ available: CGFloat) -> CGFloat {
        min(max(280, available * 0.38), 420)
    }

    /// How many whole lanes fit in `available` points (at least 200 pt each, 10 pt apart).
    nonisolated static func visibleLanes(available: CGFloat, lanes: Int) -> Int {
        max(1, min(lanes, Int((available + 10) / 210)))
    }

    /// Lanes share the room so whole lanes show (at least 200 pt each); the rest come into view with the cursor.
    nonisolated static func laneWidth(available: CGFloat, lanes: Int) -> CGFloat {
        let fitting = visibleLanes(available: available, lanes: lanes)
        return max(200, (available - CGFloat(fitting - 1) * 10) / CGFloat(fitting))
    }

    /// The first lane to show so that `visible` lanes fill the row and the cursor's lane is one of them.
    nonisolated static func firstVisibleLane(remembered: Int, cursor: Int, visible: Int, count: Int) -> Int {
        guard count > visible else { return 0 }
        var first = min(max(0, remembered), count - visible)
        if cursor < first {
            first = cursor
        } else if cursor >= first + visible {
            first = cursor - visible + 1
        }
        return max(0, min(first, count - visible))
    }

    /// The lanes that fit, side by side. When there are more, the window follows the cursor's lane and the header's
    /// pager moves it; lanes never sit half-clipped at an edge.
    private func lanes(_ value: QuickPanelBoardResults, layout: LaneLayout) -> some View {
        laneRow(value, lanes: layout.shown, width: layout.width)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// "1–4 of 5 lanes" with back and forward buttons that move the cursor to the lane just out of view.
    private func lanePager(_ layout: LaneLayout) -> some View {
        let first = layout.first
        let end = layout.shown.upperBound
        return HStack(spacing: 4) {
            Text("\(first + 1)–\(end) of \(layout.count) lanes")
                .monospacedDigit()
                .panelText(.callout)
                .foregroundStyle(Ink.secondary)
                .padding(.trailing, 2)
            QuickPanelCircleButton(systemName: "chevron.left", label: "Previous lane") {
                guard first > 0 else { return }
                controller.selectBoardCard(lane: first - 1, card: 0, openDetail: false)
            }
            .opacity(first > 0 ? 1 : 0.4)
            QuickPanelCircleButton(systemName: "chevron.right", label: "Next lane") {
                guard end < layout.count else { return }
                controller.selectBoardCard(lane: end, card: 0, openDetail: false)
            }
            .opacity(end < layout.count ? 1 : 0.4)
        }
        .fixedSize()
    }

    private func laneRow(_ value: QuickPanelBoardResults, lanes: Range<Int>, width: CGFloat) -> some View {
        let tickets = ticketsByID
        return HStack(alignment: .top, spacing: PascalMetrics.cardSpacing) {
            ForEach(Array(lanes), id: \.self) { index in
                let lane = value.columns[index]
                VStack(alignment: .leading, spacing: 4) {
                    laneHeader(lane, active: index == board.cursor.lane)
                    cards(lane, laneIndex: index, tickets: tickets)
                }
                .frame(width: width)
                .frame(maxHeight: .infinity, alignment: .top)
                .contentShape(Rectangle())
                .onTapGesture {
                    if lane.cards.isEmpty {
                        controller.selectBoardCard(lane: index, card: 0, openDetail: false)
                    }
                }
            }
        }
    }

    /// A lane's quiet label with its card count; the cursor's lane reads brighter.
    private func laneHeader(_ lane: QuickPanelBoardResults.Lane, active: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(lane.column.title)
                .panelText(.section)
                .foregroundStyle(active ? Ink.title : Ink.secondary)
                .lineLimit(1)
            Text("\(lane.cards.count)")
                .panelText(.section, weight: .regular)
                .foregroundStyle(Ink.tertiary)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 2)
        .frame(height: 22, alignment: .bottomLeading)
        .help("Column ID: \(lane.column.id)")
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    /// One lane's cards; the cursor's lane scrolls to keep the selected card (j/k, gg/G) in view. Lanes paged into
    /// view are new views, so they also scroll on appear (`initial`) to the card row h/l kept.
    private func cards(
        _ lane: QuickPanelBoardResults.Lane, laneIndex: Int, tickets: [String: LuunaTicketRecord]
    ) -> some View {
        ScrollViewReader { proxy in
            cardList(lane, laneIndex: laneIndex, tickets: tickets)
                .onChange(of: board.cursor, initial: true) { _, cursor in
                    guard cursor.lane == laneIndex else { return }
                    proxy.scrollTo(cursor.card)
                }
        }
    }

    private func cardList(
        _ lane: QuickPanelBoardResults.Lane, laneIndex: Int, tickets: [String: LuunaTicketRecord]
    ) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 8) {
                if lane.cards.isEmpty {
                    Text("No cards")
                        .panelText(.callout)
                        .foregroundStyle(Ink.tertiary)
                        .frame(maxWidth: .infinity, minHeight: PascalMetrics.rowHeight)
                        .overlay(
                            RoundedRectangle(cornerRadius: PascalMetrics.cardCornerRadius, style: .continuous)
                                .strokeBorder(Ink.subtleRule, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                        )
                }
                ForEach(Array(lane.cards.enumerated()), id: \.offset) { index, card in
                    let selected = laneIndex == board.cursor.lane && index == board.cursor.card
                    QuickPanelBoardCard(
                        card: card,
                        ticket: card.ticketID.flatMap { tickets[$0] },
                        selected: selected,
                        onSelect: { controller.selectBoardCard(lane: laneIndex, card: index, openDetail: false) },
                        onOpen: { controller.selectBoardCard(lane: laneIndex, card: index, openDetail: true) }
                    )
                    .id(index)
                }
            }
            .padding(.bottom, 4)
        }
        .scrollIndicators(.never)
    }

    /// Why nothing is shown: never "empty" for a read that did not succeed.
    static func unreadText(
        _ state: LuunaReadState, origin: LuunaOrigin, project: String?, name: String = "Board"
    ) -> String {
        if name == "Board", project == nil { return "Choose a Luuna project with [ or ], or on Projects." }
        if state == .unavailable(.notChecked) { return "Reading the \(name.lowercased())…" }
        return "\(name) could not be read: \(LuunaStatusWords.describe(state, origin: origin).text)."
    }

    /// The header's source line: when the board was read, or that what is shown is stale and why; and, when ticket
    /// changes cannot run, that the Board is read-only and why.
    static func observedText(
        _ observation: LuunaObservation<LuunaBoard>, origin: LuunaOrigin, readOnly: String? = nil
    ) -> String {
        if observation.isShowingRetainedValue, let last = observation.lastSuccessAt {
            let words = LuunaStatusWords.describe(observation.state, origin: origin).text
            return "Stale, read \(ObservedSource.time(last)); latest read: \(words) · read-only"
        }
        guard let last = observation.lastSuccessAt else { return "" }
        let read = "Read \(ObservedSource.time(last))"
        return readOnly.map { "\(read) · read-only: \($0)" } ?? read
    }
}
