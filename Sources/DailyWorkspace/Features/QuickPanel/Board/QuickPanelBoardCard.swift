import AppKit
import DailyCore
import SwiftUI

/// The selected ticket beside the lanes, as `lu show-ticket` returned it: status, revision, priority and labels
/// verbatim as tags, then the intent and acceptance criteria rendered as Markdown. While the Board can write, its
/// buttons do what e, x and o do. A ticket that could not be read says why.
@MainActor
struct QuickPanelBoardTicketDetail: View {
    @ObservedObject var controller: QuickPanelController
    @ObservedObject var board: QuickPanelBoard
    @ObservedObject var work: LuunaWorkStore
    @ObservedObject var luuna: LuunaStore
    private typealias Ink = QuickPanelPascalSkin.Ink

    var body: some View {
        if let ticket = work.selectedTicket.value, ticket.id == work.selectedTicketID {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: 8) {
                    Text(verbatim: ticket.id)
                        .panelText(.codeSmall)
                        .foregroundStyle(Ink.tertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 0)
                    changeButtons(ticket)
                    QuickPanelCircleButton(systemName: "xmark", label: "Close detail") {
                        board.showsDetail = false
                    }
                }
                Text(ticket.title)
                    .panelText(.title)
                    .foregroundStyle(Ink.title)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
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
                let markdown = QuickPanelTicketText.compose(
                    intent: ticket.intent ?? "", criteria: ticket.acceptanceCriteria ?? [])
                if !markdown.isEmpty {
                    QuickPanelMarkdownDocumentView(text: markdown)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                } else {
                    Spacer(minLength: 0)
                }
                if let updated = ticket.updatedAt {
                    Text("Updated \(updated)")
                        .panelText(.caption)
                        .foregroundStyle(Ink.tertiary)
                }
            }
            .padding(.bottom, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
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

    /// Edit, and close or reopen by the ticket's native status: the same actions as e, x and o. None while the
    /// Board is read-only.
    @ViewBuilder
    private func changeButtons(_ ticket: LuunaTicketRecord) -> some View {
        if controller.boardReadOnlyReason == nil {
            QuickPanelCircleButton(systemName: "pencil", label: "Edit ticket (e)") { controller.editBoardTicket() }
            if ticket.status?.rawValue == "closed" {
                QuickPanelCircleButton(systemName: "arrow.uturn.backward", label: "Reopen ticket (o)") {
                    controller.askBoardChange(.reopen)
                }
            } else {
                QuickPanelCircleButton(systemName: "checkmark.circle", label: "Close ticket (x)") {
                    controller.askBoardChange(.close)
                }
            }
        }
    }
}

/// A close or reopen waiting for y, or why the last ticket key did nothing or a change failed. Never hidden: an error
/// stays until the next Board key.
@MainActor
struct QuickPanelBoardChangeLine: View {
    @ObservedObject var controller: QuickPanelController
    @ObservedObject var board: QuickPanelBoard
    private typealias Ink = QuickPanelPascalSkin.Ink

    var body: some View {
        if let confirmation = board.confirmation {
            HStack(spacing: 8) {
                QuickPanelStatusDot(status: "attention")
                Text(confirmation.prompt)
                    .panelText(.callout, weight: .medium)
                    .foregroundStyle(Ink.title)
                    .truncationMode(.middle)
                    .layoutPriority(-1)
                Spacer(minLength: 8)
                QuickPanelCircleButton(systemName: "checkmark", label: "\(confirmation.change.verb) ticket") {
                    controller.confirmBoardChange()
                }
                QuickPanelCircleButton(systemName: "xmark", label: "Cancel") { board.confirmation = nil }
            }
            .lineLimit(1)
            .padding(.horizontal, 12)
            .frame(height: PascalMetrics.rowHeight)
            .background(
                RoundedRectangle(cornerRadius: PascalMetrics.cardCornerRadius, style: .continuous).fill(Ink.coralSoft))
        } else if let notice = board.notice {
            Text(notice)
                .panelText(.callout)
                .foregroundStyle(Ink.coral)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.updatesFrequently)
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
        case .success, .neutral: (PascalInk.secondary, PascalInk.header)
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
