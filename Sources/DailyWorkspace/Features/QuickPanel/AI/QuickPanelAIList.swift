import AppKit
import SwiftUI

/// The AI page's Raycast-style action panel for actions (⌘K), models (⇧⌘M) and `/` commands: an elevated
/// `titleBox` popover with a quiet title, 32 pt rows (leading symbol, title, trailing per-key key caps) and, for
/// the lists that filter, the typed query on its bottom edge. It hugs its rows up to `maxHeight`.
@MainActor
struct QuickPanelAIList: View {
    struct Row: Identifiable {
        let id: String
        let title: String
        let symbol: String
        var keys = ""
        var detail = ""
        /// A `/` command shown in SF Mono before the title (`/new  New Chat`).
        var command = ""
        var checked = false
        var destructive = false
    }

    static let width: CGFloat = 360
    static let rowHeight: CGFloat = 32
    private static let rowSpacing: CGFloat = 2
    private static let listPadding: CGFloat = 6

    var title = ""
    let rows: [Row]
    let selected: Int
    let query: String?
    let placeholder: String
    let status: String?
    var maxHeight: CGFloat = 320
    var onClose: (() -> Void)?
    let run: (Int) -> Void
    private typealias Ink = QuickPanelPascalSkin.Ink

    private var message: String? { status ?? (rows.isEmpty ? "No matches" : nil) }

    /// The rows' own height, so a short list is a short popover and a long one scrolls.
    private var listHeight: CGFloat {
        let rowsHeight =
            rows.isEmpty ? 0 : CGFloat(rows.count) * Self.rowHeight + CGFloat(rows.count - 1) * Self.rowSpacing
        let content = rowsHeight + (message == nil ? 0 : PascalMetrics.rowHeight) + Self.listPadding * 2
        let chrome =
            (title.isEmpty ? 0 : PascalMetrics.sectionHeight + 0.5) + (query == nil ? 0 : PascalMetrics.rowHeight + 0.5)
        return max(min(content, maxHeight - chrome), Self.rowHeight + Self.listPadding * 2)
    }

    var body: some View {
        VStack(spacing: 0) {
            if !title.isEmpty {
                header
                QuickPanelHairline()
            }
            list
            if let query {
                QuickPanelHairline()
                searchLine(query)
            }
        }
        .frame(width: Self.width)
        // `titleBox` over the opaque panel base, so the chat under the popover never shows through.
        .background(
            RoundedRectangle(cornerRadius: PascalMetrics.modalCornerRadius, style: .continuous)
                .fill(Ink.titleBox)
                .background(
                    RoundedRectangle(cornerRadius: PascalMetrics.modalCornerRadius, style: .continuous)
                        .fill(Ink.overlayOpaque))
        )
        .overlay(
            RoundedRectangle(cornerRadius: PascalMetrics.modalCornerRadius, style: .continuous)
                .strokeBorder(Ink.idleRule, lineWidth: 0.5)
        )
        .clipShape(RoundedRectangle(cornerRadius: PascalMetrics.modalCornerRadius, style: .continuous))
        .shadow(color: .black.opacity(0.35), radius: 20, y: 8)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title.isEmpty ? "Commands" : title)
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text(title)
                .panelText(.section)
                .foregroundStyle(Ink.secondary)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            if let onClose {
                QuickPanelCircleButton(systemName: "xmark", label: "Close", action: onClose)
            }
        }
        .padding(.leading, 12)
        .padding(.trailing, 4)
        .frame(height: PascalMetrics.sectionHeight)
    }

    private var list: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: Self.rowSpacing) {
                    if let message {
                        Text(message)
                            .panelText(.subtitle)
                            .foregroundStyle(status == nil ? Ink.tertiary : Ink.secondary)
                            .lineLimit(2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 8)
                            .frame(minHeight: PascalMetrics.rowHeight)
                    }
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                        QuickPanelAIListRow(row: row, selected: index == selected) {
                            run(index)
                        }
                        .id(row.id)
                    }
                }
                .padding(Self.listPadding)
            }
            .frame(height: listHeight)
            .onChange(of: selected) { _, index in
                if rows.indices.contains(index) { proxy.scrollTo(rows[index].id) }
            }
        }
    }

    /// The filter the controller types into: a caret, then the query or the placeholder.
    private func searchLine(_ query: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .panelIcon(.inline)
                .foregroundStyle(Ink.tertiary)
            HStack(spacing: 1) {
                if query.isEmpty {
                    caret
                    Text(placeholder).foregroundStyle(Ink.tertiary)
                } else {
                    Text(query).foregroundStyle(Ink.primary)
                    caret
                }
            }
            .panelText(.body)
            .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .frame(height: PascalMetrics.rowHeight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(query.isEmpty ? placeholder : "Filter: \(query)")
    }

    private var caret: some View {
        Rectangle()
            .fill(Ink.cyan)
            .frame(width: 1.5, height: PanelText.body.size + 2)
            .accessibilityHidden(true)
    }
}

/// The popover over the Chat pane for the current layer: Actions (⌘K), Models (⇧⌘M), or the `/` commands
/// matching the draft. Actions and models sit bottom-trailing, commands bottom-leading above Ask.
@MainActor
struct QuickPanelAIMenus: View {
    @ObservedObject var controller: QuickPanelController
    @ObservedObject var popup: QuickPanelAIPopup
    /// The draft (for `/` commands) and the answer state (for Stop) decide which rows show.
    @ObservedObject var navigation: AppNavigation
    @ObservedObject var assistant: AssistantSession
    @ObservedObject var preferences: Preferences
    let maxHeight: CGFloat

    var body: some View {
        switch popup.layer {
        case .actions:
            QuickPanelAIList(
                title: "Actions",
                rows: controller.aiFilteredActions.map {
                    .init(id: $0.id, title: $0.title, symbol: $0.symbol, keys: $0.keys, destructive: $0.destructive)
                },
                selected: popup.listIndex, query: popup.listQuery, placeholder: "Search actions…", status: nil,
                maxHeight: maxHeight,
                onClose: { popup.layer = .chat },
                run: { index in
                    let actions = controller.aiFilteredActions
                    guard actions.indices.contains(index) else { return }
                    popup.layer = .chat
                    actions[index].perform()
                })
        case .models:
            QuickPanelAIList(
                title: "Models",
                rows: controller.aiModelOptions.map { option in
                    .init(
                        id: option.id, title: option.name, symbol: "cpu",
                        detail: option.name == option.id ? "" : option.id,
                        checked: option.id == preferences.selectedAssistantModel)
                },
                selected: popup.listIndex, query: popup.listQuery, placeholder: "Search models…",
                status: popup.modelsStatus, maxHeight: maxHeight,
                onClose: { popup.layer = .chat },
                run: { index in
                    let options = controller.aiModelOptions
                    if options.indices.contains(index) { controller.selectModel(options[index]) }
                })
        case .chat:
            let slash = controller.aiSlashActions
            if !slash.isEmpty {
                QuickPanelAIList(
                    title: "Commands",
                    rows: slash.map {
                        .init(id: $0.id, title: $0.title, symbol: $0.symbol, keys: $0.keys, command: $0.command)
                    },
                    selected: popup.listIndex, query: nil, placeholder: "", status: nil, maxHeight: maxHeight
                ) { index in
                    if slash.indices.contains(index) { slash[index].perform() }
                }
            }
        }
    }
}

@MainActor
private struct QuickPanelAIListRow: View {
    let row: QuickPanelAIList.Row
    let selected: Bool
    let action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false
    private typealias Ink = QuickPanelPascalSkin.Ink

    private var titleInk: Color {
        if row.destructive { return Ink.coral }
        if !row.command.isEmpty { return Ink.secondary }
        return selected ? Ink.title : Ink.primary
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: row.symbol)
                .panelIcon(.inline)
                .frame(width: 18)
                .foregroundStyle(row.destructive ? Ink.coral : (selected ? Ink.primary : Ink.secondary))
            HStack(spacing: 8) {
                if !row.command.isEmpty {
                    Text(row.command)
                        .panelText(.code)
                        .foregroundStyle(selected ? Ink.title : Ink.primary)
                        .layoutPriority(1)
                }
                Text(row.title)
                    .panelText(.body)
                    .foregroundStyle(titleInk)
            }
            Spacer(minLength: 12)
            if !row.detail.isEmpty {
                Text(row.detail)
                    .panelText(.codeSmall)
                    .foregroundStyle(Ink.tertiary)
                    .truncationMode(.middle)
            } else if !row.keys.isEmpty {
                QuickPanelKeyCaps(keys: row.keys)
            }
            if row.checked {
                Image(systemName: "checkmark")
                    .panelIcon(.small)
                    .foregroundStyle(Ink.cyan)
            }
        }
        .lineLimit(1)
        .padding(.horizontal, 8)
        .frame(height: QuickPanelAIList.rowHeight)
        .background(
            RoundedRectangle(cornerRadius: PascalMetrics.rowCornerRadius, style: .continuous)
                .fill(selected ? Ink.selection : (hovered ? Ink.hover : .clear))
        )
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        .onTapGesture(perform: action)
        .animation(reduceMotion ? nil : PascalMetrics.motion, value: selected)
        .animation(reduceMotion ? nil : PascalMetrics.motion, value: hovered)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            [row.command, row.title, row.checked ? "selected" : ""].filter { !$0.isEmpty }.joined(separator: " ")
        )
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { action() }
    }
}

extension QuickPanelController {
    private func runSelectedAIListRow() {
        let index = aiPopup.listIndex
        if aiPopup.layer == .models {
            let options = aiModelOptions
            if options.indices.contains(index) { selectModel(options[index]) }
        } else {
            let actions = aiFilteredActions
            guard actions.indices.contains(index) else { return }
            aiPopup.layer = .chat
            actions[index].perform()
        }
    }

    func handleAIListKey(keyCode: UInt16, characters: String, modifiers: NSEvent.ModifierFlags) -> Bool {
        let count = aiPopup.layer == .models ? aiModelOptions.count : aiFilteredActions.count
        switch keyCode {
        case 125, 48: moveAIList(by: 1, count: count)
        case 126: moveAIList(by: -1, count: count)
        case 36, 76: runSelectedAIListRow()
        case 51, 117:
            if !aiPopup.listQuery.isEmpty { aiPopup.listQuery.removeLast() }
        default:
            if modifiers.contains(.command) || modifiers.contains(.control) { return false }
            if characters.unicodeScalars.allSatisfy({ $0.value >= 32 && $0.value < 0xF700 }) {
                aiPopup.listQuery += characters
            }
        }
        return true
    }

    func moveAIList(by offset: Int, count: Int) {
        guard count > 0 else { return }
        aiPopup.listIndex = (aiPopup.listIndex + offset + count) % count
    }
}
