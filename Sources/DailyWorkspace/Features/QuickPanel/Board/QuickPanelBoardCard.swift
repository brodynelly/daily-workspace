import AppKit
import DailyCore
import SwiftUI

/// The selected ticket beside the lanes, as `lu show-ticket` returned it: status, revision, priority and labels
/// verbatim as tags, then intent and acceptance criteria. A ticket that could not be read says why.
@MainActor
struct QuickPanelBoardTicketDetail: View {
    @ObservedObject var board: QuickPanelBoard
    @ObservedObject var work: LuunaWorkStore
    @ObservedObject var luuna: LuunaStore
    private typealias Ink = QuickPanelPascalSkin.Ink

    var body: some View {
        if let ticket = work.selectedTicket.value, ticket.id == work.selectedTicketID {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .center, spacing: 8) {
                        Text(verbatim: ticket.id)
                            .panelText(.codeSmall)
                            .foregroundStyle(Ink.tertiary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: 0)
                        QuickPanelCircleButton(systemName: "xmark", label: "Close detail") {
                            board.showsDetail = false
                        }
                    }
                    Text(ticket.title)
                        .panelText(.title)
                        .foregroundStyle(Ink.title)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    ChipFlow(spacing: 4) {
                        if let status = ticket.status {
                            QuickPanelBoardTag.native(status.rawValue)
                                .accessibilityLabel(Text(verbatim: "Ticket status \(status.rawValue)"))
                        }
                        QuickPanelBadgePill(text: "rev \(ticket.revision)")
                        if let priority = ticket.nativePriority {
                            QuickPanelBadgePill(text: "Priority \(priority)")
                        }
                        ForEach(ticket.nativeLabels, id: \.self) { QuickPanelBadgePill(text: $0) }
                    }
                    if let intent = ticket.intent, !intent.isEmpty {
                        Text(intent)
                            .panelText(.body)
                            .foregroundStyle(Ink.primary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let criteria = ticket.acceptanceCriteria, !criteria.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 6) {
                                Text("Acceptance criteria")
                                    .panelText(.section)
                                    .foregroundStyle(Ink.secondary)
                                Text("\(criteria.count)")
                                    .panelText(.section, weight: .regular)
                                    .foregroundStyle(Ink.tertiary)
                            }
                            .padding(.top, 2)
                            .accessibilityElement(children: .combine)
                            .accessibilityAddTraits(.isHeader)
                            ForEach(Array(criteria.enumerated()), id: \.offset) { _, line in
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    Image(systemName: "circle")
                                        .panelIcon(.micro)
                                        .foregroundStyle(Ink.tertiary)
                                        .accessibilityHidden(true)
                                    Text(line)
                                        .panelText(.subtitle)
                                        .foregroundStyle(Ink.primary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                    }
                    if let updated = ticket.updatedAt {
                        Text("Updated \(updated)")
                            .panelText(.caption)
                            .foregroundStyle(Ink.tertiary)
                    }
                }
                .padding(.bottom, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
            }
            .scrollIndicators(.never)
        } else {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(verbatim: work.selectedTicketID ?? "")
                        .panelText(.codeSmall)
                        .foregroundStyle(Ink.tertiary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    QuickPanelCircleButton(systemName: "xmark", label: "Close detail") {
                        board.showsDetail = false
                    }
                }
                Text(
                    QuickPanelBoardView.unreadText(
                        work.selectedTicket.state, origin: luuna.origin, project: nil, name: "Ticket")
                )
                .panelText(.subtitle)
                .foregroundStyle(
                    work.selectedTicket.state == .unavailable(.notChecked) ? Ink.secondary : Ink.coral
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
    }
}

/// A native Luuna value (ticket status or run state) as a tag: the words verbatim, coloured by the same tone the main
/// window gives them. Blue running, coral attention or failure, amber interrupted; everything else neutral.
private enum QuickPanelBoardTag {
    static func native(_ word: String, prefix: String = "") -> QuickPanelBadgePill {
        let colors = colors(LuunaStatusWords.tone(forNative: LuunaNativeValue(rawValue: word)))
        return QuickPanelBadgePill(text: prefix + word, tint: colors.tint, background: colors.ground)
    }

    private static func colors(_ tone: Tone) -> (tint: Color, ground: Color) {
        switch tone {
        case .active: (PascalInk.cyan, PascalInk.cyanSoft)
        case .danger, .attention: (PascalInk.coral, PascalInk.coralSoft)
        case .interrupted: (PascalInk.gold, PascalInk.goldSoft)
        case .success, .neutral: (PascalInk.footer, PascalInk.header)
        }
    }
}

/// A centred unread state: a light symbol over the reason.
struct QuickPanelBoardMessage: View {
    let symbol: String
    let text: String
    let color: Color
    private typealias Ink = QuickPanelPascalSkin.Ink

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: symbol)
                .panelIcon(.hero)
                .foregroundStyle(Ink.tertiary)
                .accessibilityHidden(true)
            Text(text)
                .panelText(.body)
                .foregroundStyle(color)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// One board card: ticket ID, title, then the native status, kind, priority, labels and run state as tags.
@MainActor
struct QuickPanelBoardCard: View {
    let card: LuunaBoardCard
    let ticket: LuunaTicketRecord?
    let selected: Bool
    let onSelect: () -> Void
    let onOpen: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false
    @State private var lastTapTime: TimeInterval = 0
    private typealias Ink = QuickPanelPascalSkin.Ink

    private var hasTags: Bool {
        card.kind.rawValue != "ticket" || ticket?.status != nil || ticket?.nativePriority != nil
            || !(ticket?.nativeLabels.isEmpty ?? true) || card.state != nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if card.ticketID != nil || card.state != nil {
                HStack(spacing: 6) {
                    if let id = card.ticketID {
                        Text(verbatim: id)
                            .panelText(.codeSmall)
                            .foregroundStyle(Ink.tertiary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Spacer(minLength: 4)
                    if let state = card.state {
                        QuickPanelStatusDot(status: state.rawValue)
                    }
                }
            }
            Text(card.title)
                .panelText(.body)
                .foregroundStyle(selected ? Ink.title : Ink.primary)
                .multilineTextAlignment(.leading)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
            if hasTags {
                ChipFlow(spacing: 4) {
                    if let status = ticket?.status {
                        QuickPanelBoardTag.native(status.rawValue)
                            .accessibilityLabel(Text(verbatim: "Ticket status \(status.rawValue)"))
                    }
                    if card.kind.rawValue != "ticket" { QuickPanelBadgePill(text: card.kind.rawValue) }
                    if let priority = ticket?.nativePriority { QuickPanelBadgePill(text: "Priority \(priority)") }
                    ForEach(ticket?.nativeLabels ?? [], id: \.self) { QuickPanelBadgePill(text: $0) }
                    if let state = card.state {
                        QuickPanelBoardTag.native(state.rawValue, prefix: "run ")
                            .accessibilityLabel(Text(verbatim: "Agent run \(state.rawValue)"))
                    }
                }
            }
        }
        .padding(PascalMetrics.rowPadding + 1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: PascalMetrics.cardCornerRadius, style: .continuous)
                .fill(selected ? Ink.selection : (hovered ? Ink.hover : Ink.pane))
        )
        .overlay(
            RoundedRectangle(cornerRadius: PascalMetrics.cardCornerRadius, style: .continuous)
                .strokeBorder(
                    selected ? Ink.activeRule : (hovered ? Ink.idleRule : Ink.subtleRule),
                    lineWidth: selected ? 1 : 0.5
                )
        )
        .contentShape(RoundedRectangle(cornerRadius: PascalMetrics.cardCornerRadius, style: .continuous))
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
