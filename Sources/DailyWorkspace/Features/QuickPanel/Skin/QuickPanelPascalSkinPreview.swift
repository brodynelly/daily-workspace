import AppKit
import SwiftUI

extension QuickPanelPascalSkin {
    // MARK: Preview Card

    var preview: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let text = controller.attentionPreview {
                Text(text)
                    .panelMonoFont(12)
                    .foregroundStyle(Ink.primary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 8) {
                    previewPillButton("Focus agent ↵", accent: true) { controller.activateSelected() }
                    previewPillButton("Dismiss ⌘⌫", destructive: true) { controller.activateSelected(remove: true) }
                }
            } else if route == .calendar, let snapshot = controller.calendarSnapshot {
                QuickPanelCalendar(snapshot: snapshot) {
                    controller.open(.calendar)
                    controller.model?.navigation.showSettings(tab: .permissions)
                }
                previewPillButton("Open Calendar in Daily Workspace", accent: true) {
                    controller.open(.calendar)
                }
            } else if music, let error = controller.music.errorMessage {
                Text("Music Access Error")
                    .panelFont(13, weight: .semibold)
                    .foregroundStyle(Ink.notice)
                Text(error)
                    .panelFont(12.5)
                    .foregroundStyle(Ink.footer)
                    .fixedSize(horizontal: false, vertical: true)
            } else if let row = controller.rows.indices.contains(controller.selectedIndex)
                ? controller.rows[controller.selectedIndex] : nil
            {
                Text(row.title)
                    .panelFont(14, weight: .semibold)
                    .foregroundStyle(Ink.title)
                if !row.detail.isEmpty {
                    Text(row.detail)
                        .panelFont(13)
                        .foregroundStyle(Ink.footer)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 8) {
                    if !row.group.isEmpty { QuickPanelBadgePill(text: row.group) }
                    if !row.status.isEmpty {
                        QuickPanelBadgePill(
                            text: row.status,
                            tint: badgeTint(for: row, hasAttention: row.status == "attention"),
                            background: row.status == "attention" ? Ink.coral.opacity(0.14) : Ink.header
                        )
                    }
                    if !row.keys.isEmpty && !row.id.hasPrefix("agent:") { rowKeyCaps(row.keys) }
                }
                if let runID = row.nativeRunID, let model = controller.model,
                    model.luunaWork.selectedRunID == runID
                {
                    let work = model.luunaWork
                    if let detail = work.selectedRun.value {
                        Text("Run state: \(detail.state.rawValue)")
                            .panelFont(12)
                            .foregroundStyle(Ink.meta)
                    }
                    if work.follower.isFollowing {
                        Text("Following run events…")
                            .panelFont(12)
                            .foregroundStyle(Ink.cyan)
                    }
                    let eventState = LuunaStatusWords.describe(
                        work.follower.events.state, origin: model.luuna.origin
                    ).text
                    Text("Events: \(eventState)")
                        .panelFont(12)
                        .foregroundStyle(Ink.meta)
                    if let events = work.follower.events.value {
                        ForEach(events.suffix(12), id: \.sequence) { event in
                            Text(verbatim: "#\(event.sequence) \(event.fields["type"]?.stringValue ?? "event")")
                                .panelMonoFont(11)
                                .foregroundStyle(Ink.meta)
                            if let chunk = event.fields["payload"]?["chunk"]?.stringValue {
                                Text(verbatim: String(chunk.prefix(2_000)))
                                    .panelMonoFont(11.5)
                                    .foregroundStyle(Ink.primary)
                                    .textSelection(.enabled)
                            }
                        }
                    }
                }
                HStack(spacing: 8) {
                    if row.nativeRunID != nil || row.action != nil || route == .system || route == .music
                        || route == .attention
                    {
                        previewPillButton("Open selection ↵", accent: true) { controller.activateSelected() }
                    }
                    if row.alternate != nil {
                        previewPillButton("Workspace actions ⌘↵") { controller.activateSelected(alternate: true) }
                    }
                    if row.remove != nil || controller.attentionIdentities[row.id] != nil {
                        previewPillButton("Dismiss / Close ⌘⌫", destructive: true) {
                            controller.activateSelected(remove: true)
                        }
                    }
                }
            } else {
                Text(route.title)
                    .panelFont(14, weight: .semibold)
                    .foregroundStyle(Ink.title)
                Text(route.detail)
                    .panelFont(13)
                    .foregroundStyle(Ink.footer)
            }
            if route == .attention {
                previewPillButton("All agents") { controller.navigate(to: .agents) }
            }
            if music {
                Text(controller.music.summary)
                    .panelFont(12)
                    .foregroundStyle(Ink.meta)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityLabel("\(route.title) preview")
    }

    private func previewPillButton(
        _ title: String, accent: Bool = false, destructive: Bool = false, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(title)
                .panelFont(12, weight: .medium)
                .foregroundStyle(destructive ? Ink.coral : (accent ? Ink.title : Ink.footer))
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(
                    Capsule().fill(
                        destructive ? Ink.coral.opacity(0.14) : (accent ? Ink.activePill : Ink.header)
                    )
                )
                .overlay(
                    Capsule().strokeBorder(
                        destructive ? Ink.coral.opacity(0.3) : Ink.subtleRule, lineWidth: 0.5
                    )
                )
        }
        .buttonStyle(.plain)
    }

    var command: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 9) {
                Image(systemName: "magnifyingglass").foregroundStyle(Ink.inactiveTitle)
                TextField("Type to search \(route.title)", text: $controller.query)
                    .textFieldStyle(.plain)
                    .focused($searchFocused)
                    .onTapGesture { controller.focusSearch() }
                    .accessibilityLabel("Search \(route.title)")
            }
            Text(statusLine)
                .panelFont(11.5)
                .foregroundStyle(statusIsNormal ? Ink.meta : Ink.notice)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .accessibilityLabel("Search and command pane")
        .onAppear { DispatchQueue.main.async { searchFocused = controller.focusedPane == "command" } }
    }

    var statusLine: String {
        controller.error
            ?? (music
                ? controller.music.summary
                : "\(controller.rows.count) \(controller.rows.count == 1 ? "item" : "items") · \(route.title)")
    }

    var statusIsNormal: Bool {
        controller.error == nil && (!music || controller.music.errorMessage == nil)
    }

    var footer: some View {
        HStack(spacing: 14) {
            let hints = controller.vimHints
            ForEach(hints.indices, id: \.self) { index in
                QuickPanelKeyCaps(keys: hints[index].0, label: hints[index].1)
            }
        }
        .panelFont(11)
        .lineLimit(1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(controller.vimHints.map { "\($0.0) \($0.1)" }.joined(separator: ", "))
    }
}

/// Interactive 36pt frosted row with smooth hover and selection fill (`8pt` continuous corner radius).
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
            .padding(.horizontal, 8)
            .frame(height: PascalMetrics.rowHeight)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: PascalMetrics.rowCornerRadius, style: .continuous)
                    .fill(
                        selected
                            ? (focused ? Ink.selection : Ink.selection.opacity(0.55))
                            : (hovered ? Ink.pane : .clear)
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
