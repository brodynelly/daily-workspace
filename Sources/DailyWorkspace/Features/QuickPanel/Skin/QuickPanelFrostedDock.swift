import Foundation
import SwiftUI

extension QuickPanelPascalSkin {
    // MARK: Footer Action Bar

    private static let dockRoutes: [(route: QuickPanelRoute, title: String)] = [
        (.home, "Home"),
        (.shortcuts, "Shortcuts"),
        (.agents, "Agents"),
        (.attention, "Attention"),
        (.daily, "Daily"),
        (.board, "Board"),
        (.monitor, "Monitor"),
    ]

    /// One bar along the bottom (the Claude palette's footer): route tabs on the left, the selected row's actions
    /// (or the page's own keys) and `Actions ⌘K` on the right. The route row stays the same on every page: when space
    /// runs out the actions drop first, then the tabs turn to their symbols (the current one keeps its name), and
    /// they scroll last, so nothing clips.
    var footerBar: some View {
        let hints = footerHints
        return ViewThatFits(in: .horizontal) {
            footerRow(routeTabs(), hints: hints)
            footerRow(routeTabs(), hints: Array(hints.prefix(4)))
            footerRow(routeTabs(), hints: Array(hints.prefix(3)))
            footerRow(routeTabs(), hints: Array(hints.prefix(2)))
            footerRow(routeTabs(), hints: Array(hints.prefix(1)))
            footerRow(routeTabs(symbols: true), hints: Array(hints.prefix(2)))
            footerRow(routeTabs(symbols: true), hints: Array(hints.prefix(1)))
            footerRow(ScrollView(.horizontal, showsIndicators: false) { routeTabs(symbols: true) }, hints: [])
        }
        .padding(.horizontal, PascalMetrics.listInset)
        .frame(height: PascalMetrics.footerHeight)
        .frame(maxWidth: .infinity)
        .background(Ink.footerBar)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Panel footer")
    }

    private func footerRow(_ tabs: some View, hints: [QuickPanelFooterHintItem]) -> some View {
        HStack(spacing: PascalMetrics.rowSpacing) {
            tabs
            Spacer(minLength: 0)
            if !hints.isEmpty {
                HStack(spacing: showsSubmodeHints ? 10 : 4) {
                    ForEach(Array(hints.enumerated()), id: \.offset) { index, hint in
                        QuickPanelFooterHint(
                            item: hint, primary: index == 0 && !showsSubmodeHints, compact: showsSubmodeHints)
                    }
                }
                .fixedSize()
            }
            if hints.count < footerHints.count {
                Menu {
                    ForEach(Array(footerHints.dropFirst(hints.count).enumerated()), id: \.offset) { _, hint in
                        if let action = hint.action {
                            Button("\(hint.label)  \(hint.keys)", action: action)
                        } else {
                            Text("\(hint.label)  \(hint.keys)")
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle").panelIcon(.small)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("More page keys")
                .accessibilityLabel("More page keys")
            }
            QuickPanelHairline(vertical: true)
                .frame(height: 16)
            actionsButton
        }
    }

    /// The route tabs and AI. With `symbols`, every tab but the current one shows only its route's symbol.
    private func routeTabs(symbols: Bool = false) -> some View {
        let aiVisible = controller.aiPopup.isVisible
        let currentShown = Self.dockRoutes.contains { $0.route == route }
        return HStack(spacing: 2) {
            ForEach(Self.dockRoutes, id: \.route) { entry in
                let active = !aiVisible && route == entry.route
                QuickPanelFooterTab(
                    title: entry.title,
                    systemName: symbols ? entry.route.symbol : nil,
                    showsTitle: !symbols || active,
                    active: active,
                    showsPip: entry.route == .attention && controller.waitingCount > 0
                ) {
                    if aiVisible { controller.toggleAIPopup() }
                    controller.navigate(to: entry.route)
                }
            }

            if !currentShown && !aiVisible {
                QuickPanelFooterTab(
                    title: route.title, systemName: symbols ? route.symbol : nil, showsTitle: true, active: true,
                    showsPip: false
                ) {
                    controller.navigate(to: route)
                }
            }

            QuickPanelHairline(vertical: true)
                .frame(height: 14)
                .padding(.horizontal, 4)

            QuickPanelFooterTab(
                title: "AI", systemName: "sparkles", showsTitle: !symbols || aiVisible, active: aiVisible,
                showsPip: false
            ) {
                controller.toggleAIPopup()
            }
        }
        .fixedSize()
    }

    /// The selected row's actions, or the page's own keys on pages that take the keyboard.
    private var footerHints: [QuickPanelFooterHintItem] {
        if showsSubmodeHints {
            return controller.vimHints
                .filter { $0.0 != "⌘K" }
                .map { QuickPanelFooterHintItem(label: $0.1, keys: $0.0, action: nil) }
        }
        guard controller.rows.indices.contains(controller.selectedIndex) else { return [] }
        // In the search field ⌘⌫ edits text, so the row action needs Tab to the results first.
        let searchOwnsDelete = controller.focusedPane == "command"
        return actionHints(for: controller.rows[controller.selectedIndex]).map { hint in
            let keys = searchOwnsDelete && hint.keys == "⌘⌫" ? "⇥ ⌘⌫" : hint.keys
            return QuickPanelFooterHintItem(label: hint.label, keys: keys, action: footerAction(for: hint.keys))
        }
    }

    /// Clicking a footer action does what its key does.
    func footerAction(for keys: String) -> (() -> Void)? {
        switch keys {
        case "↵": return { _ = controller.handleKey(keyCode: 36) }
        case "⌘↵": return { controller.activateSelected(alternate: true) }
        case "⌘⌫": return { controller.activateSelected(remove: true) }
        default: return nil
        }
    }

    private var actionsButton: some View {
        let ai = controller.aiPopup.isVisible
        return QuickPanelFooterHint(
            item: QuickPanelFooterHintItem(
                label: "Actions", keys: "⌘K",
                action: {
                    if ai { controller.aiPopup.show(.actions) } else { controller.toggleCommandPalette() }
                }),
            primary: true, compact: false
        )
        .help(ai ? "Actions (⌘K)" : "Commands (⌘K)")
    }

    // MARK: Toast

    struct ToastPayload: Equatable {
        let text: String
        let isError: Bool
        var informational = false
    }

    var activeToast: ToastPayload? {
        if let error = controller.error, !error.isEmpty { return ToastPayload(text: error, isError: true) }
        if let toast = controller.toastMessage, !toast.isEmpty {
            return ToastPayload(text: toast, isError: false, informational: controller.toastIsInformational)
        }
        return nil
    }

    /// A notice or error floating just above the footer; clicking it dismisses it.
    func toastPill(text: String, isError: Bool, informational: Bool = false) -> some View {
        let shape = RoundedRectangle(cornerRadius: PascalMetrics.cardCornerRadius, style: .continuous)
        return HStack(spacing: 8) {
            Image(
                systemName: isError
                    ? "exclamationmark.triangle.fill" : (informational ? "info.circle.fill" : "checkmark.circle.fill")
            )
            .panelIcon(.small)
            .foregroundStyle(isError ? Ink.coral : Ink.secondary)
            Text(text)
                .panelText(.callout, weight: .medium)
                .foregroundStyle(isError ? Ink.coral : Ink.primary)
                .lineLimit(2)
                .truncationMode(.middle)
            Image(systemName: "xmark")
                .panelIcon(.micro)
                .foregroundStyle(Ink.tertiary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(shape.fill(Ink.toast))
        .overlay(shape.strokeBorder(isError ? Ink.coral.opacity(0.4) : Ink.idleRule, lineWidth: 0.5))
        .shadow(color: .black.opacity(0.4), radius: 12, y: 4)
        .fixedSize(horizontal: false, vertical: true)
        .contentShape(shape)
        .onTapGesture {
            if isError {
                controller.reportError(nil)
            } else {
                controller.dismissToast()
            }
        }
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel("Dismiss \(isError ? "error" : "notice"): \(text)")
    }
}

/// One action in the footer: its label, then its keys as caps (Raycast's `Open ↵`).
struct QuickPanelFooterHintItem {
    let label: String
    let keys: String
    let action: (() -> Void)?
}

@MainActor
private struct QuickPanelFooterHint: View {
    let item: QuickPanelFooterHintItem
    let primary: Bool
    let compact: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false
    private typealias Ink = PascalInk

    private var label: String {
        let trimmed = item.label.trimmingCharacters(in: .whitespaces)
        return trimmed.prefix(1).uppercased() + trimmed.dropFirst()
    }

    /// ⌘⌫ closes a session or dismisses an attention item, so it reads in the attention colour, never like Open.
    private var destructive: Bool { item.keys.hasSuffix("⌘⌫") }

    var body: some View {
        if let action = item.action {
            Button(action: action) { content }
                .buttonStyle(.plain)
                .onHover { hovered = $0 }
                .animation(reduceMotion ? nil : PascalMetrics.motion, value: hovered)
        } else {
            content
        }
    }

    private var content: some View {
        HStack(spacing: 6) {
            Text(label)
                .panelText(compact ? .caption : .callout, weight: compact ? nil : .medium)
                .foregroundStyle(destructive ? Ink.coral : primary || hovered ? Ink.primary : Ink.secondary)
                .lineLimit(1)
            QuickPanelKeyCaps(keys: item.keys)
        }
        .padding(.horizontal, compact ? 0 : 6)
        .frame(height: PascalMetrics.controlSize)
        .background(
            RoundedRectangle(cornerRadius: PascalMetrics.controlCornerRadius, style: .continuous)
                .fill(hovered ? Ink.hover : .clear)
        )
        .contentShape(Rectangle())
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label), \(item.keys)")
        .accessibilityAddTraits(item.action == nil ? [] : .isButton)
    }
}

/// A route tab in the footer: a text chip (or just its symbol when space is short), filled while it is the current
/// page.
@MainActor
private struct QuickPanelFooterTab: View {
    let title: String
    var systemName: String?
    var showsTitle = true
    let active: Bool
    let showsPip: Bool
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false
    private typealias Ink = PascalInk

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let systemName {
                    Image(systemName: systemName)
                        .panelIcon(.small)
                        .foregroundStyle(active ? Ink.cyan : (hovered ? Ink.primary : Ink.secondary))
                }
                if showsTitle {
                    Text(title)
                        .panelText(.callout, weight: .medium)
                        .foregroundStyle(active ? Ink.title : (hovered ? Ink.primary : Ink.secondary))
                }
                if showsPip {
                    Circle()
                        .fill(Ink.coral)
                        .shadow(color: Ink.coral.opacity(0.8), radius: 3)
                        .frame(width: 6, height: 6)
                }
            }
            .padding(.horizontal, 8)
            .frame(minWidth: PascalMetrics.controlSize, minHeight: PascalMetrics.controlSize)
            .background(
                RoundedRectangle(cornerRadius: PascalMetrics.controlCornerRadius, style: .continuous)
                    .fill(active ? Ink.activePill : (hovered ? Ink.hover : .clear))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .animation(reduceMotion ? nil : PascalMetrics.motion, value: hovered)
        .animation(reduceMotion ? nil : PascalMetrics.motion, value: active)
        .help(showsTitle ? "" : title)
        .accessibilityAddTraits(active ? .isSelected : [])
        .accessibilityLabel(showsPip ? "\(title), waiting attention" : title)
    }
}
