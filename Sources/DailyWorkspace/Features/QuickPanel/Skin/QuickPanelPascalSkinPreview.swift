import AppKit
import SwiftUI

extension QuickPanelPascalSkin {
    // MARK: Preview Card

    /// The selected item's detail: its title, a secondary description and tags (Raycast's list detail). Its
    /// actions are in the footer.
    var preview: some View {
        VStack(alignment: .leading, spacing: PascalMetrics.rowSpacing) {
            if let text = controller.attentionPreview {
                Text(text)
                    .panelText(.code)
                    .foregroundStyle(Ink.primary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else if route == .calendar, let snapshot = controller.calendarSnapshot {
                QuickPanelCalendar(snapshot: snapshot) {
                    controller.open(.calendar)
                    controller.model?.navigation.showSettings(tab: .permissions)
                }
                previewButton("Open Calendar in Daily Workspace") { controller.open(.calendar) }
            } else if music, let error = controller.music.errorMessage {
                Text("Music access error")
                    .panelText(.title)
                    .foregroundStyle(Ink.notice)
                Text(error)
                    .panelText(.subtitle)
                    .foregroundStyle(Ink.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if let row = controller.rows.indices.contains(controller.selectedIndex)
                ? controller.rows[controller.selectedIndex] : nil
            {
                rowDetail(row)
            } else {
                Text(route.title)
                    .panelText(.title)
                    .foregroundStyle(Ink.title)
                Text(route.detail)
                    .panelText(.subtitle)
                    .foregroundStyle(Ink.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if route == .attention {
                previewButton("All agents") { controller.navigate(to: .agents) }
            }
            if music {
                Text(controller.music.summary)
                    .panelText(.callout)
                    .foregroundStyle(Ink.tertiary)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityLabel("\(route.title) preview")
    }

    @ViewBuilder
    private func rowDetail(_ row: QuickPanelDataRow) -> some View {
        Text(row.title)
            .panelText(.title)
            .foregroundStyle(Ink.title)
            .fixedSize(horizontal: false, vertical: true)
        if !row.detail.isEmpty {
            Text(row.detail)
                .panelText(.subtitle)
                .foregroundStyle(Ink.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        if !row.group.isEmpty || !row.status.isEmpty {
            HStack(spacing: 6) {
                if !row.group.isEmpty { QuickPanelBadgePill(text: row.group) }
                if !row.status.isEmpty {
                    let attention = route == .attention && controller.attentionIdentities[row.id] != nil
                    QuickPanelBadgePill(
                        text: row.status, tint: badgeTint(for: row, hasAttention: attention),
                        background: badgeGround(for: row, hasAttention: attention))
                }
            }
        }
        if let runID = row.nativeRunID, let model = controller.model, model.luunaWork.selectedRunID == runID {
            runEvents(model)
        }
        if let path = controller.markdownPreviewPath {
            QuickPanelHairline()
                .padding(.vertical, 2)
            QuickPanelMarkdownFileView(path: path, vaultRoot: controller.model?.vaultSession.vault?.root)
        }
    }

    /// The selected Luuna run's state and its latest events, as the runtime reports them.
    @ViewBuilder
    private func runEvents(_ model: AppModel) -> some View {
        let work = model.luunaWork
        QuickPanelHairline()
            .padding(.vertical, 2)
        if let detail = work.selectedRun.value {
            Text("Run state: \(detail.state.rawValue)")
                .panelText(.callout)
                .foregroundStyle(Ink.secondary)
        }
        if work.follower.isFollowing {
            Text("Following run events…")
                .panelText(.callout)
                .foregroundStyle(Ink.cyan)
        }
        let eventState = LuunaStatusWords.describe(work.follower.events.state, origin: model.luuna.origin).text
        Text("Events: \(eventState)")
            .panelText(.callout)
            .foregroundStyle(Ink.secondary)
        if let events = work.follower.events.value {
            ForEach(events.suffix(12), id: \.sequence) { event in
                Text(verbatim: "#\(event.sequence) \(event.fields["type"]?.stringValue ?? "event")")
                    .panelText(.codeSmall)
                    .foregroundStyle(Ink.tertiary)
                if let chunk = event.fields["payload"]?["chunk"]?.stringValue {
                    Text(verbatim: String(chunk.prefix(2_000)))
                        .panelText(.code)
                        .foregroundStyle(Ink.primary)
                        .textSelection(.enabled)
                }
            }
        }
    }

    private func previewButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .panelText(.callout, weight: .medium)
                .foregroundStyle(Ink.primary)
                .padding(.horizontal, PascalMetrics.rowPadding)
                .frame(height: PascalMetrics.controlSize)
                .background(
                    RoundedRectangle(cornerRadius: PascalMetrics.controlCornerRadius, style: .continuous)
                        .fill(Ink.header)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// One selectable list row: `PascalMetrics.rowHeight` tall, its content padded by `rowPadding`, with the
/// `selection` fill (dimmed while another pane has focus) and a weaker `hover` fill, both `rowCornerRadius`.
@MainActor
struct QuickPanelFrostedRow<Content: View>: View {
    let selected: Bool
    let focused: Bool
    var activatesOnSingleClick: Bool = false
    let onSelect: () -> Void
    let onActivate: () -> Void
    @ViewBuilder let content: Content

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false
    @State private var lastTapTime: TimeInterval = 0
    private typealias Ink = PascalInk

    var body: some View {
        content
            .padding(.horizontal, PascalMetrics.rowPadding)
            .frame(height: PascalMetrics.rowHeight)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: PascalMetrics.rowCornerRadius, style: .continuous)
                    .fill(
                        selected
                            ? (focused ? Ink.selection : Ink.selection.opacity(0.5))
                            : (hovered ? Ink.hover : .clear)
                    )
            )
            .contentShape(Rectangle())
            .onHover { hovered = $0 }
            .onTapGesture { handleTap() }
            .accessibilityAction { onActivate() }
            .animation(reduceMotion ? nil : PascalMetrics.motion, value: selected)
            .animation(reduceMotion ? nil : PascalMetrics.motion, value: hovered)
    }

    private func handleTap() {
        let now = ProcessInfo.processInfo.systemUptime
        if activatesOnSingleClick {
            if lastTapTime == 0 || now - lastTapTime > NSEvent.doubleClickInterval {
                lastTapTime = now
                onActivate()
            }
            return
        }
        let eventClickCount =
            NSApp.currentEvent?.type == .leftMouseUp ? (NSApp.currentEvent?.clickCount ?? 0) : 0
        let isDoubleClick =
            lastTapTime > 0 && (eventClickCount >= 2 || now - lastTapTime <= NSEvent.doubleClickInterval)
        if isDoubleClick {
            lastTapTime = 0
            onActivate()
        } else {
            lastTapTime = now
            onSelect()
        }
    }
}

/// Column widths kept for shared path-truncation helper and layout calculations.
enum QuickPanelColumns {
    static let leading: CGFloat = 8
    static let trailing: CGFloat = 12
    static let gutter: CGFloat = 20
    static let number: CGFloat = 30

    static func widths(for total: CGFloat, music: Bool) -> [CGFloat] {
        let shares: [CGFloat] = music ? [0.38, 0.25, 0.25, 0.12] : [0.25, 0.56, 0.19]
        let available = max(0, total - leading - trailing - number - gutter * CGFloat(shares.count))
        return [number] + shares.map { (available * $0).rounded(.down) }
    }

    static func isPath(_ text: String) -> Bool { text.hasPrefix("~/") || text.hasPrefix("/") }
}
