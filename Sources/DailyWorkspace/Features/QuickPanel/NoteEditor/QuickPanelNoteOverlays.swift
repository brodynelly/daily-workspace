import SwiftUI

/// The `/` menu: a small filtered list under the `/` (above it when there is no room below). The text view keeps
/// focus; ↑/↓, Return and Esc reach it through the popup's key monitor.
struct QuickPanelNoteSlashMenu: View {
    @ObservedObject var editor: QuickPanelNoteEditor
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let width: CGFloat = 220
    static let rowHeight: CGFloat = 28
    static let visibleRows = 7

    var body: some View {
        GeometryReader { geometry in
            if let slash = editor.slash {
                let matches = editor.slashMatches
                let height = CGFloat(min(matches.count, Self.visibleRows)) * Self.rowHeight + 8
                let below = slash.caret.maxY + 4
                let fitsBelow = below + height <= geometry.size.height - PascalMetrics.footerHeight
                let x = min(max(slash.caret.minX - 6, 8), max(8, geometry.size.width - Self.width - 8))
                let y = fitsBelow ? below : max(8, slash.caret.minY - 4 - height)
                menu(matches: matches, selected: slash.selected)
                    .frame(width: Self.width, height: height)
                    .offset(x: x, y: y)
                    .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : PascalMetrics.motion, value: editor.slash == nil)
    }

    private func menu(matches: [QuickPanelNoteSlashCommand], selected: Int) -> some View {
        let shape = RoundedRectangle(cornerRadius: PascalMetrics.cardCornerRadius, style: .continuous)
        return ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(Array(matches.enumerated()), id: \.element) { index, command in
                        HStack(spacing: 8) {
                            Image(systemName: command.symbol)
                                .panelIcon(.small)
                                .foregroundStyle(index == selected ? PascalInk.primary : PascalInk.secondary)
                                .frame(width: 18)
                            Text(command.title)
                                .panelText(.subtitle)
                                .foregroundStyle(index == selected ? PascalInk.title : PascalInk.primary)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 8)
                        .frame(height: Self.rowHeight)
                        .background(
                            RoundedRectangle(cornerRadius: PascalMetrics.controlCornerRadius, style: .continuous)
                                .fill(index == selected ? PascalInk.selection : .clear)
                        )
                        .contentShape(Rectangle())
                        .onTapGesture { editor.choose(command) }
                        .id(command)
                        .accessibilityElement(children: .combine)
                        .accessibilityAddTraits(index == selected ? [.isButton, .isSelected] : .isButton)
                    }
                }
                .padding(4)
            }
            .scrollIndicators(.never)
            .onChange(of: selected) { _, index in
                if matches.indices.contains(index) { proxy.scrollTo(matches[index]) }
            }
        }
        .background(shape.fill(PascalInk.titleBox))
        .overlay(shape.strokeBorder(PascalInk.idleRule, lineWidth: 0.5))
        .clipShape(shape)
        .shadow(color: .black.opacity(0.4), radius: 16, y: 8)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Insert")
    }
}

/// The ⌘K actions panel, Raycast's "Search for actions…" popover anchored bottom-right above the toolbar, over a
/// light scrim that closes it when clicked.
struct QuickPanelNoteActionsPanel: View {
    @ObservedObject var editor: QuickPanelNoteEditor

    static let width: CGFloat = 340
    static let labelHeight: CGFloat = 26

    var body: some View {
        let items = editor.visibleActions
        ZStack(alignment: .bottomTrailing) {
            PascalInk.scrim
                .contentShape(Rectangle())
                .onTapGesture { editor.toggleActions() }
                .accessibilityHidden(true)
            popover(items)
                .frame(width: Self.width)
                .padding(.trailing, PascalMetrics.listInset)
                .padding(.bottom, PascalMetrics.footerHeight + 8)
        }
    }

    private func popover(_ items: [QuickPanelNoteActionItem]) -> some View {
        let shape = RoundedRectangle(cornerRadius: PascalMetrics.modalCornerRadius, style: .continuous)
        let groups = items.indices.filter { $0 == 0 || items[$0 - 1].group != items[$0].group }.count
        let listHeight = CGFloat(items.count) * PascalMetrics.menuRowHeight + CGFloat(groups) * Self.labelHeight + 12
        return VStack(spacing: 0) {
            HStack {
                Text(editor.actionsQuery.isEmpty ? "Search for actions…" : editor.actionsQuery)
                    .panelText(.body)
                    .foregroundStyle(editor.actionsQuery.isEmpty ? PascalInk.tertiary : PascalInk.primary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .frame(height: PascalMetrics.searchHeight + 8)
            QuickPanelHairline()
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        if index == 0 || items[index - 1].group != item.group {
                            Text(item.group)
                                .panelText(.section)
                                .foregroundStyle(PascalInk.secondary)
                                .padding(.horizontal, 8)
                                .padding(.bottom, 5)
                                .frame(height: Self.labelHeight, alignment: .bottomLeading)
                                .accessibilityAddTraits(.isHeader)
                        }
                        row(item, selected: index == editor.actionsSelection)
                    }
                    if items.isEmpty {
                        Text("No matching action")
                            .panelText(.subtitle)
                            .foregroundStyle(PascalInk.tertiary)
                            .frame(maxWidth: .infinity)
                            .frame(height: 44)
                    }
                }
                .padding(6)
            }
            .scrollIndicators(.never)
            .frame(height: min(max(listHeight, 56), 360))
        }
        .background(shape.fill(PascalInk.titleBox))
        .overlay(shape.strokeBorder(PascalInk.idleRule, lineWidth: 0.5))
        .clipShape(shape)
        .contentShape(shape)
        .onTapGesture {}
        .shadow(color: .black.opacity(0.45), radius: 28, y: 14)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Note actions")
    }

    private func row(_ item: QuickPanelNoteActionItem, selected: Bool) -> some View {
        let tint = item.isDestructive ? PascalInk.coral : (item.isEnabled ? PascalInk.primary : PascalInk.tertiary)
        return HStack(spacing: PascalMetrics.rowSpacing) {
            Image(systemName: item.symbol)
                .panelIcon(.inline)
                .foregroundStyle(item.isDestructive ? PascalInk.coral : PascalInk.secondary)
                .frame(width: 18)
            Text(item.title)
                .panelText(.body)
                .foregroundStyle(tint)
                .lineLimit(1)
            Spacer(minLength: 12)
            if !item.keys.isEmpty { QuickPanelKeyCaps(keys: item.keys) }
        }
        .padding(.horizontal, 8)
        .frame(height: PascalMetrics.menuRowHeight)
        .background(
            RoundedRectangle(cornerRadius: PascalMetrics.rowCornerRadius, style: .continuous)
                .fill(selected ? PascalInk.selection : .clear)
        )
        .contentShape(Rectangle())
        .onTapGesture { editor.performAction(item) }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}

/// "Save changes before closing?" asked inline over the note: Save (Return), Discard (⌘D) or Keep Editing (Esc).
/// Typed text is never dropped without this answer.
struct QuickPanelNoteCloseAsk: View {
    @ObservedObject var editor: QuickPanelNoteEditor
    @ObservedObject var document: QuickPanelNoteDocument
    let pending: QuickPanelNoteEditor.Pending

    private var message: String {
        let name = document.title.isEmpty ? "this note" : "“\(document.title)”"
        switch pending {
        case .close: return "Save changes to \(name) before closing?"
        case .replace: return "Save changes to \(name) before opening another note?"
        }
    }

    var body: some View {
        ZStack {
            PascalInk.scrim
                .contentShape(Rectangle())
                .onTapGesture {}
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 12) {
                Text(message)
                    .panelText(.headline)
                    .foregroundStyle(PascalInk.title)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Your typed text stays in the editor until you choose.")
                    .panelText(.subtitle)
                    .foregroundStyle(PascalInk.secondary)
                HStack(spacing: 8) {
                    button("Keep Editing", keys: "esc") { editor.resolve(.keepEditing) }
                    Spacer(minLength: 0)
                    button("Discard", keys: "⌘D", tint: PascalInk.coral) { editor.resolve(.discard) }
                    button(editor.isResolving ? "Saving…" : "Save", keys: "↵", prominent: true) {
                        editor.resolve(.save)
                    }
                }
                .disabled(editor.isResolving)
            }
            .padding(PascalMetrics.edgeInset)
            .frame(width: 380)
            .background(
                RoundedRectangle(cornerRadius: PascalMetrics.modalCornerRadius, style: .continuous)
                    .fill(PascalInk.titleBox)
            )
            .overlay(
                RoundedRectangle(cornerRadius: PascalMetrics.modalCornerRadius, style: .continuous)
                    .strokeBorder(PascalInk.idleRule, lineWidth: 0.5)
            )
            .shadow(color: .black.opacity(0.45), radius: 28, y: 14)
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isModal)
        }
    }

    private func button(
        _ title: String, keys: String, tint: Color = PascalInk.primary, prominent: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(title).panelText(.callout, weight: .medium).foregroundStyle(tint)
                Text(keys).panelText(.keycap).foregroundStyle(PascalInk.tertiary)
            }
            .padding(.horizontal, 10)
            .frame(height: PascalMetrics.controlSize + 4)
            .background(
                RoundedRectangle(cornerRadius: PascalMetrics.controlCornerRadius, style: .continuous)
                    .fill(prominent ? PascalInk.activePill : PascalInk.hover)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }
}
