import Foundation
import SwiftUI

extension QuickPanelPascalSkin {
    // MARK: Header & Search

    var headerBar: some View {
        HStack(spacing: 10) {
            if controller.canGoBack {
                QuickPanelCircleButton(systemName: "chevron.left", label: "Back") {
                    controller.goBack()
                }
                .transition(reduceMotion ? .identity : .opacity.combined(with: .scale(scale: 0.85)))
            }

            Text(documentTitle)
                .panelFont(20, weight: .semibold)
                .foregroundStyle(Ink.title)
                .lineLimit(1)
                .truncationMode(.middle)
                .accessibilityAddTraits(.isHeader)

            Spacer(minLength: 12)

            QuickPanelStatsBar(controller: controller, attention: controller.attention)

            QuickPanelCircleButton(systemName: "xmark", label: "Close") {
                controller.hide(restoreFocus: true)
            }
        }
        .frame(height: 28)
    }

    var searchPill: some View {
        let active = searchFocused || controller.focusedPane == "command"
        return HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(active ? Ink.primary : Ink.inactiveTitle)
                .padding(.leading, 12)

            ZStack(alignment: .leading) {
                if controller.query.isEmpty {
                    Text(searchPlaceholder)
                        .panelFont(14.25)
                        .foregroundStyle(Ink.empty)
                        .lineLimit(1)
                        .allowsHitTesting(false)
                }
                TextField("", text: $controller.query)
                    .textFieldStyle(.plain)
                    .panelFont(14.25)
                    .foregroundStyle(Ink.primary)
                    .focused($searchFocused)
                    .accessibilityLabel("Search \(route.title)")
            }

            if !controller.query.isEmpty {
                Button {
                    controller.query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12.5))
                        .foregroundStyle(Ink.meta)
                }
                .buttonStyle(.plain)
                .padding(.trailing, 10)
                .help("Clear search")
                .accessibilityLabel("Clear search")
            } else if !active {
                QuickPanelKeyCaps(keys: "/")
                    .padding(.trailing, 10)
            } else {
                Spacer().frame(width: 12)
            }
        }
        .frame(height: PascalMetrics.searchHeight)
        .background(Capsule().fill(Ink.pane.opacity(active ? 1.0 : 0.6)))
        .overlay(Capsule().strokeBorder(active ? Ink.activeRule : Ink.searchRule, lineWidth: 1))
        .contentShape(Capsule())
        .onTapGesture { controller.focusSearch() }
        .onAppear {
            if controller.focusedPane == "command" {
                DispatchQueue.main.async { searchFocused = true }
            }
        }
        .animation(reduceMotion ? nil : PascalMetrics.motion, value: active)
    }

    // MARK: Floating Dock & Toast

    private static let dockRoutes: [(route: QuickPanelRoute, title: String)] = [
        (.home, "Home"),
        (.shortcuts, "Shortcuts"),
        (.agents, "Agents"),
        (.attention, "Attention"),
        (.daily, "Daily"),
        (.board, "Board"),
        (.monitor, "Monitor"),
        (.music, "Music"),
    ]

    var modeDock: some View {
        ViewThatFits(in: .horizontal) {
            dockItems
            ScrollView(.horizontal, showsIndicators: false) {
                dockItems
            }
        }
        .background(
            Capsule()
                .fill(Ink.band)
                .overlay(Capsule().strokeBorder(Ink.idleRule, lineWidth: 0.5))
                .shadow(color: .black.opacity(0.4), radius: 14, y: 6)
        )
    }

    private var dockItems: some View {
        let currentInDock = Self.dockRoutes.contains { $0.route == route }
        return HStack(spacing: 4) {
            ForEach(Self.dockRoutes, id: \.route) { entry in
                QuickPanelDockButton(
                    title: entry.title,
                    active: !controller.aiPopup.isVisible && route == entry.route,
                    showsPip: entry.route == .attention && controller.waitingCount > 0
                ) {
                    if controller.aiPopup.isVisible { controller.toggleAIPopup() }
                    controller.navigate(to: entry.route)
                }
            }

            if !currentInDock && !controller.aiPopup.isVisible {
                QuickPanelDockButton(title: route.title, active: true, showsPip: false) {
                    controller.navigate(to: route)
                }
            }

            Rectangle()
                .fill(Ink.idleRule)
                .frame(width: 0.5, height: 14)
                .padding(.horizontal, 2)

            QuickPanelDockButton(
                title: "AI",
                systemName: "sparkles",
                active: controller.aiPopup.isVisible,
                showsPip: false
            ) {
                controller.toggleAIPopup()
            }
        }
        .padding(4)
    }

    struct ToastPayload: Equatable {
        let text: String
        let isError: Bool
    }

    var activeToast: ToastPayload? {
        if let error = controller.error, !error.isEmpty { return ToastPayload(text: error, isError: true) }
        if let toast = controller.toastMessage, !toast.isEmpty { return ToastPayload(text: toast, isError: false) }
        return nil
    }

    func toastPill(text: String, isError: Bool) -> some View {
        HStack(spacing: 6) {
            if isError {
                Circle()
                    .fill(Ink.coral)
                    .frame(width: 6, height: 6)
            }
            Text(text)
                .panelFont(12.5, weight: .medium)
                .foregroundStyle(isError ? Ink.coral : Ink.primary)
                .lineLimit(1)
                .truncationMode(.middle)
            if isError {
                Image(systemName: "xmark")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(Ink.coral.opacity(0.8))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .frame(maxWidth: 520)
        .background(Capsule().fill(Ink.toast))
        .overlay(Capsule().strokeBorder(isError ? Ink.coral.opacity(0.45) : Ink.idleRule, lineWidth: 0.5))
        .shadow(color: .black.opacity(0.45), radius: 12, y: 6)
        .contentShape(Capsule())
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

    // MARK: Titles & Search Placeholders

    private var documentTitle: String {
        if controller.aiPopup.isVisible {
            return "Assistant"
        }
        if let toolID = controller.shortcutTool {
            let tools = controller.dataProvider.snapshot.shortcutTools
            if let tool = tools.first(where: { $0.id == "shortcut:\(toolID)" }) {
                return tool.title
            }
            return toolID.capitalized
        }
        if let workspacePath = controller.workspacePath {
            return (workspacePath as NSString).lastPathComponent
        }
        if controller.sessionPage != nil {
            if case .success(let data)? = controller.agentSessions.board {
                let s = data.session
                let name = s.title ?? s.cwd.map { ($0 as NSString).lastPathComponent } ?? String(s.sessionID.prefix(8))
                return "\(s.agent.label) · \(name)"
            }
            return "Session"
        }
        switch route {
        case .shortcuts: return "Keyboard Shortcuts"
        case .agents: return "Agent Workspace"
        default: return route.title
        }
    }

    private var searchPlaceholder: String {
        if let toolID = controller.shortcutTool {
            let name =
                controller.dataProvider.snapshot.shortcutTools
                .first(where: { $0.id == "shortcut:\(toolID)" })?.title ?? toolID.capitalized
            return "Search \(name) shortcuts..."
        }
        if controller.workspacePath != nil {
            return "Filter workspace actions..."
        }
        switch route {
        case .shortcuts: return "Search tools or shortcuts..."
        case .agents: return "Filter agent sessions..."
        case .attention: return "Filter waiting agents..."
        case .music: return "Search tracks..."
        default: return "Filter \(route.title.lowercased())..."
        }
    }
}

/// A single pill button inside the floating mode switcher dock.
@MainActor
private struct QuickPanelDockButton: View {
    let title: String
    var systemName: String?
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
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(active ? Ink.cyan : Ink.inactiveTitle)
                }
                Text(title)
                    .panelFont(12.5, weight: .medium)
                    .foregroundStyle(active ? Ink.title : (hovered ? Ink.primary : Ink.inactiveTitle))
                if showsPip {
                    Circle()
                        .fill(Ink.coral)
                        .shadow(color: Ink.coral.opacity(0.8), radius: 3)
                        .frame(width: 6, height: 6)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(
                Capsule().fill(active ? Ink.activePill : (hovered ? Ink.hover.opacity(0.75) : .clear))
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .animation(reduceMotion ? nil : PascalMetrics.motion, value: hovered)
        .animation(reduceMotion ? nil : PascalMetrics.motion, value: active)
        .accessibilityAddTraits(active ? .isSelected : [])
        .accessibilityLabel(showsPip ? "\(title), waiting attention" : title)
    }
}
