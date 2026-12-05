import Foundation
import SwiftUI

extension QuickPanelPascalSkin {
    // MARK: Top Bar

    /// The search-first top bar: back, the sub-page chip, the borderless search field (or the page title where a
    /// page has no search), live accessories and close.
    var topBar: some View {
        HStack(spacing: PascalMetrics.rowSpacing) {
            if controller.canGoBack {
                QuickPanelCircleButton(systemName: "chevron.left", label: "Back") {
                    controller.goBack()
                }
                .transition(reduceMotion ? .identity : .opacity.combined(with: .scale(scale: 0.85)))
            }

            if showsTopSearch {
                if let chip = contextChip {
                    QuickPanelContextChip(symbol: chip.symbol, title: chip.title)
                }
                searchField
            } else {
                Text(documentTitle)
                    .panelText(.title)
                    .foregroundStyle(Ink.title)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: PascalMetrics.rowSpacing)
            }

            QuickPanelStatsBar(controller: controller, attention: controller.attention)

            QuickPanelCircleButton(systemName: "xmark", label: "Close") {
                controller.hide(restoreFocus: true)
            }
        }
        .padding(.horizontal, PascalMetrics.listInset + PascalMetrics.rowPadding)
        .frame(height: PascalMetrics.topBarHeight)
    }

    private var searchField: some View {
        let active = searchFocused || controller.focusedPane == "command"
        return HStack(spacing: PascalMetrics.rowSpacing) {
            Image(systemName: "magnifyingglass")
                .panelIcon(.leading)
                .foregroundStyle(active ? Ink.secondary : Ink.tertiary)
                .accessibilityHidden(true)

            ZStack(alignment: .leading) {
                if controller.query.isEmpty {
                    Text(searchPlaceholder)
                        .panelText(.search)
                        .foregroundStyle(Ink.tertiary)
                        .lineLimit(1)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                TextField("", text: $controller.query)
                    .textFieldStyle(.plain)
                    .panelText(.search)
                    .foregroundStyle(Ink.title)
                    .focused($searchFocused)
                    .accessibilityLabel("Search \(route.title)")
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if !controller.query.isEmpty {
                Button {
                    controller.query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .panelIcon(.inline)
                        .foregroundStyle(Ink.tertiary)
                        .frame(width: PascalMetrics.controlSize, height: PascalMetrics.controlSize)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Clear search")
                .accessibilityLabel("Clear search")
            }
        }
        .frame(maxHeight: .infinity)
        .contentShape(Rectangle())
        .onTapGesture { controller.focusSearch() }
        .onAppear {
            if controller.focusedPane == "command" {
                DispatchQueue.main.async { searchFocused = true }
            }
        }
    }

    // MARK: Titles & Search Placeholders

    private var shortcutToolTitle: String? {
        guard let toolID = controller.shortcutTool else { return nil }
        let tools = controller.dataProvider.snapshot.shortcutTools
        return tools.first { $0.id == "shortcut:\(toolID)" }?.title ?? toolID.capitalized
    }

    private var sessionTitle: String {
        guard case .success(let data)? = controller.agentSessions.board else { return "Session" }
        let session = data.session
        let name =
            session.title ?? session.cwd.map { ($0 as NSString).lastPathComponent }
            ?? String(session.sessionID.prefix(8))
        return "\(session.agent.label) · \(name)"
    }

    /// The sub-page the search field filters, shown as a chip before it (Raycast's command context).
    private var contextChip: (symbol: String, title: String)? {
        if let title = shortcutToolTitle { return (QuickPanelRoute.shortcuts.symbol, title) }
        if let workspacePath = controller.workspacePath {
            return (QuickPanelRoute.projects.symbol, (workspacePath as NSString).lastPathComponent)
        }
        if controller.sessionPage != nil { return (QuickPanelRoute.agents.symbol, sessionTitle) }
        return nil
    }

    var documentTitle: String {
        if controller.aiPopup.isVisible { return "Assistant" }
        if let title = shortcutToolTitle { return title }
        if let workspacePath = controller.workspacePath {
            return (workspacePath as NSString).lastPathComponent
        }
        if controller.sessionPage != nil { return sessionTitle }
        return route.title
    }

    private var searchPlaceholder: String {
        if let title = shortcutToolTitle { return "Search \(title) shortcuts…" }
        if controller.workspacePath != nil { return "Filter workspace actions…" }
        switch route {
        case .shortcuts: return "Search tools or shortcuts…"
        case .agents: return "Filter agent sessions…"
        case .attention: return "Filter waiting agents…"
        case .music: return "Search tracks…"
        default: return "Filter \(route.title.lowercased())…"
        }
    }
}

/// The sub-page a search filters: its symbol and short title on a small key-cap ground.
private struct QuickPanelContextChip: View {
    let symbol: String
    let title: String
    private typealias Ink = PascalInk

    /// Long titles keep their start and end (`Claude Code · dail…orkspace-c5`), so the chip hugs its text and stays
    /// near 200 pt.
    private var shortTitle: String {
        guard title.count > 28 else { return title }
        return "\(title.prefix(17))…\(title.suffix(10))"
    }

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
                .panelIcon(.small)
                .foregroundStyle(Ink.secondary)
            Text(shortTitle)
                .panelText(.callout, weight: .medium)
                .foregroundStyle(Ink.primary)
                .lineLimit(1)
        }
        .padding(.horizontal, 8)
        .frame(height: PascalMetrics.controlSize)
        .background(
            RoundedRectangle(cornerRadius: PascalMetrics.controlCornerRadius, style: .continuous)
                .fill(Ink.header)
        )
        .fixedSize()
        .help(title)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("In \(title)")
    }
}

/// Live accessories at the right of the top bar: agents waiting, an answer streaming, and what is playing.
/// Each is shown only while it is true and opens its page.
@MainActor
struct QuickPanelStatsBar: View {
    @ObservedObject var controller: QuickPanelController
    @ObservedObject var attention: QuickPanelAttention
    private typealias Ink = QuickPanelPascalSkin.Ink

    private var route: QuickPanelRoute { controller.currentRoute }

    var body: some View {
        let waitingCount = controller.waitingCount
        HStack(spacing: 8) {
            if let track = controller.music.status?.track, !track.name.isEmpty, route != .music {
                accessoryButton(help: "Open Music") {
                    if controller.aiPopup.isVisible { controller.toggleAIPopup() }
                    controller.navigate(to: .music)
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "music.note")
                            .panelIcon(.small)
                            .foregroundStyle(Ink.cyan)
                        Text(track.artist.isEmpty ? track.name : "\(track.name) — \(track.artist)")
                            .panelText(.callout)
                            .foregroundStyle(Ink.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    .frame(maxWidth: 200, alignment: .trailing)
                }
            }

            if controller.model?.assistant.isStreaming == true && !controller.aiPopup.isVisible {
                accessoryButton(help: "Open AI Chat") {
                    controller.toggleAIPopup()
                } label: {
                    QuickPanelBadgePill(text: "AI answering", tint: Ink.cyan, background: Ink.cyanSoft)
                }
            }

            if waitingCount > 0 && route != .attention {
                accessoryButton(help: "Open Attention") {
                    if controller.aiPopup.isVisible { controller.toggleAIPopup() }
                    controller.navigate(to: .attention)
                } label: {
                    QuickPanelBadgePill(text: "\(waitingCount) waiting", tint: Ink.coral, background: Ink.coralSoft)
                }
            }
        }
        .lineLimit(1)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Panel status")
    }

    private func accessoryButton<Label: View>(
        help: String, action: @escaping () -> Void, @ViewBuilder label: () -> Label
    ) -> some View {
        Button(action: action, label: label)
            .buttonStyle(.plain)
            .help(help)
    }
}
