import AppKit
import DailyCore
import SwiftUI

/// One command in the panel's popup. Every action stays inside the quick panel
/// unless its title says it opens Daily Workspace.
struct QuickPanelPaletteItem: Identifiable {
    let id: String
    let title: String
    let symbol: String
    var keys = ""
    var group = "Actions"
    /// Shows a checkmark: the current choice in a group of options (Interface Size).
    var checked = false
    let perform: @MainActor () -> Void
}

/// State for the popup drawn over the quick panel: ⌘K shows every command, `m` and ⌥ menus show one menu.
/// It never opens the main window by itself.
@MainActor
final class QuickPanelCommandPalette: ObservableObject {
    @Published private(set) var isVisible = false
    @Published private(set) var title = "COMMAND"
    @Published var query = "" { didSet { selectedIndex = 0 } }
    @Published var selectedIndex = 0
    /// A menu's own items; `nil` means the full command list.
    private(set) var scopedItems: [QuickPanelPaletteItem]?

    func open(title: String = "COMMAND", items: [QuickPanelPaletteItem]? = nil) {
        self.title = title
        scopedItems = items
        query = ""
        selectedIndex = 0
        isVisible = true
    }

    func close() {
        guard isVisible else { return }
        isVisible = false
        scopedItems = nil
        query = ""
    }

    func filter(_ items: [QuickPanelPaletteItem]) -> [QuickPanelPaletteItem] {
        let words = query.lowercased().split(separator: " ")
        guard !words.isEmpty else { return items }
        return items.filter { item in
            let haystack = "\(item.title) \(item.keys) \(item.group)".lowercased()
            return words.allSatisfy { haystack.contains($0) }
        }
    }
}

extension QuickPanelController {
    var paletteItems: [QuickPanelPaletteItem] {
        var items = QuickPanelRoute.visibleRoutes.map { route in
            QuickPanelPaletteItem(
                id: "route:\(route.rawValue)", title: route.title, symbol: route.symbol,
                keys: Self.vimNumberRoutes.first { $0.value == route }.map { String($0.key) } ?? "", group: "Go to"
            ) { [weak self] in self?.navigate(to: route) }
        }
        items += [
            .init(id: "open", title: "Open selection", symbol: "arrow.turn.down.left", keys: "l") { [weak self] in
                self?.activateSelected()
            },
            .init(
                id: "alternate", title: "Workspace actions", symbol: "ellipsis.rectangle", keys: "a"
            ) { [weak self] in
                self?.activateSelected(alternate: true)
            },
            .init(id: "find", title: "Find in panel", symbol: "magnifyingglass", keys: "/") { [weak self] in
                self?.focusSearch()
            },
            .init(id: "aiChat", title: "AI Chat", symbol: "sparkles", keys: "⌘J") { [weak self] in
                self?.toggleAIPopup()
            },
            .init(id: "refresh", title: "Refresh", symbol: "arrow.clockwise", keys: "r") { [weak self] in
                self?.refresh()
            },
            .init(
                id: "zoom", title: zoomed ? "Unzoom" : "Zoom", symbol: "arrow.up.left.and.arrow.down.right", keys: "z"
            ) { [weak self] in
                self?.zoomed.toggle()
            },
            .init(id: "help", title: "Help", symbol: "questionmark.circle") { [weak self] in
                self?.showHelp()
            },
            .init(id: "close", title: "Close panel", symbol: "xmark.circle", keys: "q") { [weak self] in
                self?.hide(restoreFocus: true)
            },
        ]
        items += notePaletteItems
        if onDailyScreen { items.removeAll { $0.id == "alternate" } }  // Daily rows have no workspace actions.
        items += appearancePaletteItems
        if let section = currentRoute.workspaceSection {
            items.append(
                .init(
                    id: "workspace", title: "Open \(section.title) in Daily Workspace", symbol: "macwindow",
                    group: "Daily Workspace"
                ) { [weak self] in self?.open(section) })
        }
        items.append(
            .init(
                id: "assistant", title: "Open Assistant in Daily Workspace",
                symbol: "bubble.left.and.text.bubble.right",
                group: "Daily Workspace"
            ) { [weak self] in self?.open(.assistant) })
        return items
    }

    /// Raycast-style Interface Size choices (the current one checked), then the per-view zoom.
    private var appearancePaletteItems: [QuickPanelPaletteItem] {
        let current = interfaceSize
        var items = QuickPanelInterfaceSize.allCases.map { size in
            QuickPanelPaletteItem(
                id: "interfaceSize:\(size.rawValue)", title: "Interface Size: \(size.title)",
                symbol: "textformat.size", group: "Appearance",
                checked: size == current
            ) { [weak self] in self?.setInterfaceSize(size) }
        }
        items += [
            .init(
                id: "zoomIn", title: "Zoom In", symbol: "plus.magnifyingglass", keys: "⌘+", group: "Appearance"
            ) { [weak self] in self?.zoom(by: 1) },
            .init(
                id: "zoomOut", title: "Zoom Out", symbol: "minus.magnifyingglass", keys: "⌘-", group: "Appearance"
            ) { [weak self] in self?.zoom(by: -1) },
            .init(
                id: "actualSize", title: "Actual Size", symbol: "1.magnifyingglass", keys: "⌘0", group: "Appearance"
            ) { [weak self] in self?.resetZoom() },
        ]
        return items
    }

    /// The popup's current list: one menu's items, or every command.
    var visiblePaletteItems: [QuickPanelPaletteItem] { palette.filter(palette.scopedItems ?? paletteItems) }

    func toggleCommandPalette() {
        if palette.isVisible { palette.close() } else { palette.open() }
        objectWillChange.send()
    }

    /// Shows one of the panel's menus (`m` for all of them, ⌥F/E/… for one) in the ⌘K popup's style.
    func openMenuPopup(_ name: String) {
        let menu = panelMenu(named: name)
        var items: [QuickPanelPaletteItem] = []
        for entry in menu.items {
            if let submenu = entry.submenu {
                items += submenu.items.map { menuPaletteItem($0, group: entry.title) }
            } else {
                items.append(menuPaletteItem(entry, group: name))
            }
        }
        palette.open(title: name == "Context" ? "MENU" : name.uppercased(), items: items)
        objectWillChange.send()
    }

    private func menuPaletteItem(_ item: NSMenuItem, group: String) -> QuickPanelPaletteItem {
        let command = item.representedObject as? String ?? item.title
        let route = command.hasPrefix("route:") ? QuickPanelRoute(rawValue: String(command.dropFirst(6))) : nil
        return QuickPanelPaletteItem(
            id: "\(group):\(command)", title: item.title, symbol: route?.symbol ?? Self.menuSymbol(command),
            group: group
        ) {
            if let action = item.action { NSApp.sendAction(action, to: item.target, from: item) }
        }
    }

    private static let menuSymbols: [String: String] = [
        "open": "arrow.turn.down.left", "alternate": "ellipsis.rectangle", "assistant": "sparkles",
        "workspace": "macwindow", "remove": "xmark.bin", "refresh": "arrow.clockwise", "close": "xmark.circle",
        "note:today": "calendar.badge.plus", "note:fleeting": "square.and.pencil",
        "find": "magnifyingglass", "clear": "delete.left", "back": "chevron.left", "help": "questionmark.circle",
        "playpause": "playpause", "stop": "stop", "previous": "backward", "next": "forward",
        "shuffle": "shuffle", "endShuffle": "shuffle", "volumeDown": "speaker.wave.1", "volumeUp": "speaker.wave.3",
    ]

    private static func menuSymbol(_ command: String) -> String { menuSymbols[command] ?? "circle.dashed" }

    var commandPaletteBinding: ShortcutBinding? {
        let id = AppCommand.commandPalette.id
        if let model { return KeyboardShortcutCatalog.binding(for: id, preferences: model.preferences) }
        return KeyboardShortcutCatalog.definitions.first { $0.id == id }?.defaultBinding
    }

    /// While the popup is open it owns the keyboard; ⌘-shortcuts other than ⌘K fall through to the menu bar.
    func handlePaletteKey(keyCode: UInt16, characters: String, modifiers: NSEvent.ModifierFlags) -> Bool {
        let matches = visiblePaletteItems
        switch keyCode {
        case 53: toggleCommandPalette()
        case 125, 48: movePaletteSelection(by: 1, count: matches.count)
        case 126: movePaletteSelection(by: -1, count: matches.count)
        case 36, 76:
            guard matches.indices.contains(palette.selectedIndex) else { return true }
            let item = matches[palette.selectedIndex]
            toggleCommandPalette()
            item.perform()
        case 51, 117:
            if !palette.query.isEmpty { palette.query.removeLast() }
        default:
            if modifiers.contains(.command) || modifiers.contains(.control) { return false }
            if characters.unicodeScalars.allSatisfy({ $0.value >= 32 && $0.value < 0xF700 }) {
                palette.query += characters
            }
        }
        return true
    }

    private func movePaletteSelection(by offset: Int, count: Int) {
        guard count > 0 else { return }
        palette.selectedIndex = (palette.selectedIndex + offset + count) % count
    }
}

/// The ⌘K / menu popup as a Raycast action panel: a compact popover that anchors itself bottom-trailing above the
/// footer action bar. The skin presents this view at the panel's full size over a light scrim; everything outside
/// the popover stays transparent to clicks so a tap on the scrim closes it.
@MainActor
struct QuickPanelCommandPaletteOverlay: View {
    @ObservedObject var controller: QuickPanelController
    @ObservedObject var palette: QuickPanelCommandPalette
    private typealias Ink = PascalInk

    /// Action-panel proportions. Rows are fixed height, so the popover sizes to its content without measuring.
    enum Layout {
        static let width: CGFloat = 400
        static let maxHeightFraction: CGFloat = 0.6
        static let searchHeight: CGFloat = 44
        static let rowHeight = PascalMetrics.menuRowHeight
        static let labelHeight: CGFloat = 26
        static let emptyHeight: CGFloat = 56
        /// Popover edge to a row's selection fill.
        static let listInset: CGFloat = 6
        /// Selection fill to a row's icon; `listInset + rowPadding` is where every column starts.
        static let rowPadding: CGFloat = 8
        static var contentInset: CGFloat { listInset + rowPadding }

        static func listHeight(for items: [QuickPanelPaletteItem]) -> CGFloat {
            guard !items.isEmpty else { return emptyHeight }
            let groups = items.indices.filter { $0 == 0 || items[$0 - 1].group != items[$0].group }.count
            return CGFloat(items.count) * rowHeight + CGFloat(groups) * labelHeight + 2 * listInset
        }
    }

    private var placeholder: String {
        switch palette.title {
        case "COMMAND": "Search for actions…"
        case "MENU": "Search menus…"
        default: "Search \(palette.title.capitalized) menu…"
        }
    }

    var body: some View {
        GeometryReader { geometry in
            let items = controller.visiblePaletteItems
            let bottom = PascalMetrics.footerHeight + 8
            let available = max(Layout.searchHeight + Layout.emptyHeight, geometry.size.height - bottom - 16)
            let maxHeight = min(available, max(geometry.size.height * Layout.maxHeightFraction, 200))
            let listHeight = min(Layout.listHeight(for: items), maxHeight - Layout.searchHeight - 0.5)
            popover(items: items, listHeight: max(listHeight, Layout.rowHeight))
                .frame(width: min(Layout.width, max(0, geometry.size.width - 2 * PascalMetrics.listInset)))
                .padding(.trailing, PascalMetrics.listInset)
                .padding(.bottom, bottom)
                .frame(width: geometry.size.width, height: geometry.size.height, alignment: .bottomTrailing)
        }
    }

    private func popover(items: [QuickPanelPaletteItem], listHeight: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: PascalMetrics.modalCornerRadius, style: .continuous)
        return VStack(alignment: .leading, spacing: 0) {
            searchField
            QuickPanelHairline()
            list(items)
                .frame(height: listHeight)
        }
        .background(shape.fill(Ink.titleBox))
        .overlay(shape.strokeBorder(Ink.idleRule, lineWidth: 0.5))
        .clipShape(shape)
        .contentShape(shape)
        .onTapGesture {}
        .shadow(color: .black.opacity(0.22), radius: 2, y: 1)
        .shadow(color: .black.opacity(0.45), radius: 28, y: 14)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Quick panel \(palette.title.lowercased()) actions")
    }

    private var searchField: some View {
        HStack(spacing: 0) {
            Rectangle()
                .fill(Ink.primary)
                .frame(width: 1.5, height: PanelText.body.size + 2)
                .opacity(palette.query.isEmpty ? 1 : 0)
                .accessibilityHidden(true)
            Text(palette.query.isEmpty ? placeholder : palette.query)
                .panelText(.body)
                .foregroundStyle(palette.query.isEmpty ? Ink.tertiary : Ink.primary)
                .lineLimit(1)
                .padding(.leading, palette.query.isEmpty ? 2 : 0)
            if !palette.query.isEmpty {
                Rectangle()
                    .fill(Ink.primary)
                    .frame(width: 1.5, height: PanelText.body.size + 2)
                    .padding(.leading, 1)
                    .accessibilityHidden(true)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Layout.contentInset)
        .frame(height: Layout.searchHeight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(palette.query.isEmpty ? placeholder : "Search: \(palette.query)")
    }

    private func list(_ items: [QuickPanelPaletteItem]) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        if index == 0 || items[index - 1].group != item.group {
                            Text(item.group)
                                .panelText(.section)
                                .foregroundStyle(Ink.secondary)
                                .lineLimit(1)
                                .padding(.horizontal, Layout.rowPadding)
                                .padding(.bottom, 5)
                                .frame(height: Layout.labelHeight, alignment: .bottomLeading)
                                .accessibilityAddTraits(.isHeader)
                        }
                        PaletteRow(item: item, selected: index == palette.selectedIndex) {
                            controller.toggleCommandPalette()
                            item.perform()
                        }
                        .id(item.id)
                    }
                    if items.isEmpty {
                        Text("No matching command")
                            .panelText(.subtitle)
                            .foregroundStyle(Ink.tertiary)
                            .frame(maxWidth: .infinity)
                            .frame(height: Layout.emptyHeight - 2 * Layout.listInset)
                    }
                }
                .padding(Layout.listInset)
            }
            .scrollIndicators(.never)
            .onChange(of: palette.selectedIndex) { _, index in
                if items.indices.contains(index) { proxy.scrollTo(items[index].id) }
            }
        }
    }
}

@MainActor
private struct PaletteRow: View {
    let item: QuickPanelPaletteItem
    let selected: Bool
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false
    private typealias Ink = PascalInk
    private typealias Layout = QuickPanelCommandPaletteOverlay.Layout

    var body: some View {
        HStack(spacing: PascalMetrics.rowSpacing) {
            Image(systemName: item.symbol)
                .panelIcon(.inline)
                .foregroundStyle(selected ? Ink.primary : Ink.secondary)
                .frame(width: QuickPanelPascalSkin.rowLeadingColumn)
                .accessibilityHidden(true)
            Text(item.title)
                .panelText(.body)
                .foregroundStyle(selected ? Ink.title : Ink.primary)
                .lineLimit(1)
            Spacer(minLength: 12)
            if item.checked {
                Image(systemName: "checkmark")
                    .panelIcon(.small)
                    .foregroundStyle(Ink.secondary)
                    .accessibilityLabel("Current")
            }
            if !item.keys.isEmpty { QuickPanelKeyCaps(keys: item.keys) }
        }
        .padding(.horizontal, Layout.rowPadding)
        .frame(height: Layout.rowHeight)
        .background(
            RoundedRectangle(cornerRadius: PascalMetrics.rowCornerRadius, style: .continuous)
                .fill(selected ? Ink.selection : (hovered ? Ink.hover : .clear))
        )
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        .onTapGesture(perform: action)
        .animation(reduceMotion ? nil : PascalMetrics.motion, value: selected)
        .animation(reduceMotion ? nil : PascalMetrics.motion, value: hovered)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
    }
}
