import AppKit
import SwiftUI

/// The frosted corner popover for AI actions, models, and `/` commands.
@MainActor
struct QuickPanelAIList: View {
    struct Row: Identifiable {
        let id: String
        let title: String
        let symbol: String
        var keys = ""
        var detail = ""
        var destructive = false
    }

    var title = ""
    let rows: [Row]
    let selected: Int
    let query: String?
    let placeholder: String
    let status: String?
    var onClose: (() -> Void)? = nil
    let run: (Int) -> Void
    private typealias Ink = QuickPanelPascalSkin.Ink

    var body: some View {
        VStack(spacing: 0) {
            if !title.isEmpty {
                HStack(spacing: 8) {
                    Text(title)
                        .panelFont(11.5, weight: .semibold)
                        .foregroundStyle(Ink.inactiveTitle)
                    Spacer(minLength: 0)
                    if let onClose {
                        QuickPanelCircleButton(systemName: "xmark", label: "Close", action: onClose)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.top, 10)
                .padding(.bottom, 6)
                Rectangle().fill(Ink.subtleRule).frame(height: 0.5)
            }

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        if let status {
                            Text(status)
                                .panelFont(12)
                                .foregroundStyle(Ink.meta)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(10)
                        } else if rows.isEmpty {
                            Text("No matches")
                                .panelFont(13)
                                .foregroundStyle(Ink.empty)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(10)
                        }
                        ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                            QuickPanelAIListRow(row: row, selected: index == selected) {
                                run(index)
                            }
                            .id(row.id)
                        }
                    }
                    .padding(6)
                }
                .onChange(of: selected) { _, index in
                    if rows.indices.contains(index) { proxy.scrollTo(rows[index].id) }
                }
            }

            if let query {
                Rectangle().fill(Ink.subtleRule).frame(height: 0.5)
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Ink.inactiveTitle)
                    Text(query.isEmpty ? placeholder : query)
                        .panelFont(13)
                        .foregroundStyle(query.isEmpty ? Ink.empty : Ink.primary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .lineLimit(1)
                }
                .padding(.horizontal, 12)
                .frame(height: 36)
            }
        }
        .frame(width: 380)
        .frame(maxHeight: 330)
        .fixedSize(horizontal: false, vertical: true)
        .background(
            RoundedRectangle(cornerRadius: PascalMetrics.modalCornerRadius, style: .continuous)
                .fill(Ink.titleBox)
        )
        .overlay(
            RoundedRectangle(cornerRadius: PascalMetrics.modalCornerRadius, style: .continuous)
                .strokeBorder(Ink.idleRule, lineWidth: 0.5)
        )
        .clipShape(RoundedRectangle(cornerRadius: PascalMetrics.modalCornerRadius, style: .continuous))
        .shadow(color: .black.opacity(0.5), radius: 18, y: 8)
        .padding(8)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title.isEmpty ? "Commands" : title)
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

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: row.symbol)
                .font(.system(size: 12, weight: .medium))
                .frame(width: 18)
                .foregroundStyle(row.destructive ? Ink.coral : Ink.cyan)
            Text(row.title)
                .panelFont(13.5)
                .lineLimit(1)
                .foregroundStyle(row.destructive ? Ink.coral : Ink.primary)
            Spacer(minLength: 8)
            if !row.detail.isEmpty {
                Text(row.detail)
                    .panelMonoFont(10.5)
                    .foregroundStyle(Ink.meta)
                    .lineLimit(1)
                    .truncationMode(.middle)
            } else if !row.keys.isEmpty {
                if row.keys.count > 6 {
                    Text(row.keys)
                        .panelMonoFont(10.5)
                        .foregroundStyle(Ink.meta)
                        .lineLimit(1)
                } else {
                    QuickPanelKeyCaps(keys: row.keys)
                }
            }
        }
        .padding(.horizontal, 10)
        .frame(height: PascalMetrics.rowHeight)
        .background(
            RoundedRectangle(cornerRadius: PascalMetrics.rowCornerRadius, style: .continuous)
                .fill(selected ? Ink.selection : (hovered ? Ink.pane : .clear))
        )
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        .onTapGesture(perform: action)
        .animation(reduceMotion ? nil : PascalMetrics.motion, value: selected)
        .animation(reduceMotion ? nil : PascalMetrics.motion, value: hovered)
        .accessibilityLabel(row.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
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
