import SwiftUI

/// The workspace page: a row of quiet tab chips over Overview, Git, and Harness. `[` / `]` switch tabs; the
/// footer bar shows that hint.
@MainActor
struct QuickPanelWorkspacePageView<Table: View>: View {
    @ObservedObject var controller: QuickPanelController
    @ViewBuilder let table: Table
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: PascalMetrics.cardSpacing) {
            tabStrip
            switch controller.workspaceTab {
            case .overview:
                VStack(spacing: PascalMetrics.cardSpacing) {
                    QuickPanelWorkspaceInsightsView(controller: controller, insights: controller.insights)
                    table
                }
            case .git:
                QuickPanelGitHubView(controller: controller, git: controller.gitHub)
            case .harness:
                QuickPanelHarnessView(harness: controller.harness) {
                    controller.focusedPane = "document"
                    controller.pendingVimPrefix = nil
                }
            }
        }
        .padding(.top, 2)
    }

    private var tabStrip: some View {
        HStack(spacing: 2) {
            ForEach(QuickPanelWorkspaceTab.allCases) { tab in
                QuickPanelTabChip(title: tab.title, active: controller.workspaceTab == tab) {
                    controller.selectWorkspaceTab(tab)
                }
            }
            Spacer(minLength: 0)
        }
        .animation(reduceMotion ? nil : PascalMetrics.motion, value: controller.workspaceTab)
    }
}

/// A quiet text tab: `.callout` medium, secondary until selected, then title text on the `activePill` ground.
struct QuickPanelTabChip: View {
    let title: String
    let active: Bool
    let action: () -> Void
    @State private var hovered = false
    private typealias Ink = QuickPanelPascalSkin.Ink

    var body: some View {
        Button(action: action) {
            Text(title)
                .panelText(.callout, weight: .medium)
                .foregroundStyle(active ? Ink.title : hovered ? Ink.primary : Ink.secondary)
                .lineLimit(1)
                .padding(.horizontal, 10)
                .frame(height: PascalMetrics.controlSize)
                .background(
                    RoundedRectangle(cornerRadius: PascalMetrics.controlCornerRadius, style: .continuous)
                        .fill(active ? Ink.activePill : hovered ? Ink.hover : .clear)
                )
                .contentShape(RoundedRectangle(cornerRadius: PascalMetrics.controlCornerRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .accessibilityLabel("\(title) tab")
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

/// A frosted card: `pane` fill, `subtleRule` hairline (`activeRule` when active), card radius. A quiet
/// sentence-case label heads it with an optional tertiary note on the right. `flush` drops the card's inner
/// padding to 4 pt so list rows draw their selection close to its edge, with their text under the label.
struct QuickPanelFrameBox<Content: View>: View {
    let title: String
    var trailing = ""
    var active = false
    var flush = false
    @ViewBuilder let content: Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private typealias Ink = QuickPanelPascalSkin.Ink

    var body: some View {
        VStack(alignment: .leading, spacing: flush ? 2 : 8) {
            if !title.isEmpty || !trailing.isEmpty {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(title)
                        .panelText(.section)
                        .foregroundStyle(active ? Ink.primary : Ink.secondary)
                        .lineLimit(1)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 8)
                    if !trailing.isEmpty {
                        Text(trailing)
                            .monospacedDigit()
                            .panelText(.caption)
                            .foregroundStyle(Ink.tertiary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                .padding(.horizontal, flush ? 8 : 0)
                .padding(.top, flush ? 8 : 0)
                .padding(.bottom, flush ? 4 : 0)
            }
            content
        }
        .padding(flush ? EdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4) : PascalMetrics.paneInsets)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: PascalMetrics.cardCornerRadius, style: .continuous)
                .fill(Ink.pane)
        )
        .overlay(
            RoundedRectangle(cornerRadius: PascalMetrics.cardCornerRadius, style: .continuous)
                .strokeBorder(active ? Ink.activeRule : Ink.subtleRule, lineWidth: 0.5)
        )
        .animation(reduceMotion ? nil : PascalMetrics.motion, value: active)
    }
}

/// Diff or log lines, rendered in SF Mono (`.code`), scrolled by `scroll` (a line index).
struct QuickPanelDiffLines: View {
    let lines: [QuickPanelGitPreviewLine]
    let scroll: Int
    /// Plain text (harness files) wraps and is not coloured as a diff.
    var plain = false
    private typealias Ink = QuickPanelPascalSkin.Ink

    static func color(_ line: String) -> Color {
        if line.hasPrefix("+++") || line.hasPrefix("---") { return Ink.title }
        if line.hasPrefix("+") { return Ink.cyan }
        if line.hasPrefix("-") { return Ink.coral }
        if line.hasPrefix("@@") { return Ink.gold }
        if line.hasPrefix("diff ") || line.hasPrefix("commit ") || line.hasPrefix("index ") { return Ink.title }
        if line.hasPrefix("──") { return Ink.gold }
        return Ink.primary
    }

    /// Markdown and config text: headings stand out, front matter, quotes and done items recede.
    static func plainColor(_ line: String) -> Color {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("#") { return Ink.title }
        if trimmed == "---" || trimmed.hasPrefix("> ") || trimmed.hasPrefix("- [x]") { return Ink.tertiary }
        return Ink.primary
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView([.vertical]) {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(lines) { line in
                        Text(verbatim: line.text.isEmpty ? " " : line.text)
                            .panelText(.code)
                            .foregroundStyle(plain ? Self.plainColor(line.text) : Self.color(line.text))
                            .lineLimit(plain ? nil : 1)
                            .truncationMode(.tail)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .id(line.id)
                    }
                }
                .textSelection(.enabled)
            }
            .onChange(of: scroll) { _, line in proxy.scrollTo(line, anchor: .top) }
        }
    }
}
