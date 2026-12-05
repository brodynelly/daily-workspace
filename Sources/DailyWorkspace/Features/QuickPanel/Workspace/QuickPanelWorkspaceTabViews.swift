import SwiftUI

/// The workspace page: a frosted pill tab strip over Overview, Git, and Harness.
@MainActor
struct QuickPanelWorkspacePageView<Table: View>: View {
    @ObservedObject var controller: QuickPanelController
    @ViewBuilder let table: Table
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private typealias Ink = QuickPanelPascalSkin.Ink

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                tabStrip
                QuickPanelKeyCaps(keys: "[ ]", label: "Switch")
                Spacer(minLength: 0)
            }
            switch controller.workspaceTab {
            case .overview:
                VStack(spacing: 12) {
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
        HStack(spacing: 4) {
            ForEach(Array(QuickPanelWorkspaceTab.allCases.enumerated()), id: \.element) { index, tab in
                let active = controller.workspaceTab == tab
                Button {
                    controller.selectWorkspaceTab(tab)
                } label: {
                    HStack(spacing: 5) {
                        Text("\(index + 1)")
                            .panelMonoFont(10.5)
                            .foregroundStyle(active ? Ink.cyan : Ink.meta)
                        Text(tab.title)
                            .panelFont(12.5, weight: .medium)
                            .foregroundStyle(active ? Ink.title : Ink.inactiveTitle)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(active ? Ink.activePill : .clear))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(tab.title) tab")
                .accessibilityAddTraits(active ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Capsule().fill(Ink.pane))
        .overlay(Capsule().strokeBorder(Ink.subtleRule, lineWidth: 0.5))
        .animation(reduceMotion ? nil : PascalMetrics.motion, value: controller.workspaceTab)
    }
}

/// A frosted translucent card container with an internal header row and optional count badge.
struct QuickPanelFrameBox<Content: View>: View {
    let title: String
    var trailing = ""
    var active = false
    @ViewBuilder let content: Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private typealias Ink = QuickPanelPascalSkin.Ink

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title)
                    .panelFont(12, weight: .semibold)
                    .foregroundStyle(active ? Ink.title : Ink.inactiveTitle)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if !trailing.isEmpty {
                    QuickPanelBadgePill(text: trailing)
                }
            }
            content
        }
        .padding(12)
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

/// Diff or log lines, rendered in SF Mono, scrolled by `scroll` (a line index).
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
        if trimmed == "---" || trimmed.hasPrefix("> ") || trimmed.hasPrefix("- [x]") { return Ink.meta }
        return Ink.primary
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView([.vertical]) {
                LazyVStack(alignment: .leading, spacing: 1) {
                    ForEach(lines) { line in
                        Text(verbatim: line.text.isEmpty ? " " : line.text)
                            .panelMonoFont(11.5)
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

@MainActor
struct QuickPanelGitHubView: View {
    @ObservedObject var controller: QuickPanelController
    @ObservedObject var git: QuickPanelGitHub
    @FocusState private var inputFocused: Bool
    private typealias Ink = QuickPanelPascalSkin.Ink

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let reason = git.unavailable {
                Text(reason)
                    .panelFont(13.5)
                    .foregroundStyle(Ink.empty)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                header
                GeometryReader { geometry in
                    HStack(alignment: .top, spacing: 12) {
                        sections(height: geometry.size.height)
                            .frame(width: max(240, geometry.size.width * 0.4))
                        QuickPanelFrameBox(title: previewTitle, trailing: git.loading ? "loading" : "", active: false) {
                            QuickPanelDiffLines(lines: git.preview, scroll: git.previewScroll)
                        }
                    }
                }
                prompt
            }
        }
        .panelFont(12)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Git hub")
    }

    private var previewTitle: String {
        switch git.section {
        case .files: "Diff"
        case .branches: "Log"
        case .commits: "Commit"
        case .stash: "Stash"
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            QuickPanelBadgePill(
                text: "⎇ \(git.head.branch.isEmpty ? "…" : git.head.branch)",
                tint: Ink.title,
                background: Ink.activePill
            )
            Text(
                git.head.upstream.isEmpty
                    ? "no upstream (P pushes with -u)"
                    : "→ \(git.head.upstream)  ↑\(git.head.ahead) ↓\(git.head.behind)"
            )
            .panelMonoFont(11.5)
            .foregroundStyle(git.head.ahead + git.head.behind > 0 ? Ink.gold : Ink.meta)
            .truncationMode(.middle)
            Spacer(minLength: 8)
            if let busy = git.busy {
                ProgressView().controlSize(.mini)
                Text(busy).panelFont(12).foregroundStyle(Ink.gold)
            } else if let notice = git.notice {
                Text(notice).panelFont(12).foregroundStyle(git.noticeIsError ? Ink.coral : Ink.cyan)
            }
        }
        .lineLimit(1)
    }

    private func sections(height: CGFloat) -> some View {
        let compact = max(64, min(96, (height - 30) * 0.185))
        return VStack(spacing: 10) {
            ForEach(QuickPanelGitSection.allCases, id: \.self) { section in
                let active = git.section == section
                QuickPanelFrameBox(
                    title: section.title, trailing: "\(git.count(of: section))", active: active
                ) {
                    list(section)
                }
                .frame(height: active ? nil : compact)
                .frame(maxHeight: active ? .infinity : compact)
                .contentShape(Rectangle())
                .onTapGesture {
                    controller.focusedPane = "document"
                    controller.pendingVimPrefix = nil
                    git.section = section
                }
            }
        }
    }

    @ViewBuilder
    private func list(_ section: QuickPanelGitSection) -> some View {
        let selected = git.selectedIndex(section)
        let active = git.section == section
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    switch section {
                    case .files:
                        ForEach(Array(git.files.enumerated()), id: \.element.id) { index, file in
                            row(index, selected: selected, active: active, in: section) { fileLabel(file) }
                        }
                    case .branches:
                        ForEach(Array(git.branches.enumerated()), id: \.element.id) { index, branch in
                            row(index, selected: selected, active: active, in: section) {
                                Text(branch.isHead ? "* " : "  ").foregroundStyle(Ink.cyan)
                                    + Text(branch.name).foregroundStyle(branch.isHead ? Ink.title : Ink.primary)
                                    + Text(branch.upstream.isEmpty ? "" : "  → \(branch.upstream)")
                                    .foregroundStyle(Ink.meta)
                                    + Text("  \(branch.age)").foregroundStyle(Ink.context)
                            }
                        }
                    case .commits:
                        ForEach(Array(git.commits.enumerated()), id: \.element.id) { index, commit in
                            row(index, selected: selected, active: active, in: section) {
                                Text(commit.hash).foregroundStyle(Ink.gold)
                                    + Text(" \(commit.subject)").foregroundStyle(Ink.primary)
                                    + Text("  \(commit.age)").foregroundStyle(Ink.context)
                            }
                        }
                    case .stash:
                        ForEach(Array(git.stashes.enumerated()), id: \.element.id) { index, stash in
                            row(index, selected: selected, active: active, in: section) {
                                Text(stash.ref).foregroundStyle(Ink.gold)
                                    + Text(" \(stash.subject)").foregroundStyle(Ink.primary)
                                    + Text("  \(stash.age)").foregroundStyle(Ink.context)
                            }
                        }
                    }
                }
            }
            .onChange(of: selected) { _, index in proxy.scrollTo(index) }
            .overlay {
                if git.count(of: section) == 0 {
                    Text(emptyText(section)).panelFont(12).foregroundStyle(Ink.empty)
                }
            }
        }
    }

    private func emptyText(_ section: QuickPanelGitSection) -> String {
        if git.loading { return "Reading…" }
        switch section {
        case .files: return "Working tree clean"
        case .branches: return "No branches"
        case .commits: return "No commits"
        case .stash: return "No stashes"
        }
    }

    private func fileLabel(_ file: QuickPanelGitFile) -> Text {
        let index = Text(String(file.index)).foregroundStyle(file.isConflict ? Ink.coral : Ink.cyan)
        let worktree = Text(String(file.worktree)).foregroundStyle(Ink.coral)
        let name = Text(" " + (file.originalPath.map { "\($0) → " } ?? "") + file.path)
            .foregroundStyle(file.hasStaged && !file.hasUnstaged ? Ink.cyan : Ink.primary)
        return index + worktree + name
    }

    private func row<Label: View>(
        _ index: Int, selected: Int, active: Bool, in section: QuickPanelGitSection,
        @ViewBuilder label: () -> Label
    ) -> some View {
        label()
            .panelMonoFont(11.5)
            .lineLimit(1)
            .truncationMode(.middle)
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity, minHeight: 24, alignment: .leading)
            .pascalSelection(index == selected, focused: active)
            .contentShape(Rectangle())
            .onTapGesture {
                controller.focusedPane = "document"
                controller.pendingVimPrefix = nil
                git.select(index, in: section)
            }
            .id(index)
    }

    @ViewBuilder
    private var prompt: some View {
        if let confirmation = git.confirmation {
            HStack(spacing: 8) {
                QuickPanelStatusDot(status: "attention")
                Text(confirmation.prompt)
                    .panelFont(12.5, weight: .medium)
                    .foregroundStyle(Ink.notice)
                    .truncationMode(.middle)
                    .layoutPriority(-1)
                Button {
                    controller.focusedPane = "document"
                    git.confirm()
                } label: {
                    QuickPanelKeyCaps(keys: "y", label: "confirm")
                }
                .buttonStyle(.plain)
                Button {
                    controller.focusedPane = "document"
                    git.cancelPrompt()
                } label: {
                    QuickPanelKeyCaps(keys: "n/esc", label: "cancel")
                }
                .buttonStyle(.plain)
            }
            .lineLimit(1)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Capsule().fill(Ink.pane))
            .overlay(Capsule().strokeBorder(Ink.coral.opacity(0.35), lineWidth: 0.5))
        } else if let input = git.input {
            HStack(spacing: 8) {
                Text(input.prompt).panelFont(12, weight: .semibold).foregroundStyle(Ink.cyan)
                ZStack(alignment: .leading) {
                    if git.inputText.isEmpty {
                        Text(input == .commit ? "Summary of the staged changes" : "feature/name")
                            .panelFont(13)
                            .foregroundStyle(Ink.empty)
                            .lineLimit(1)
                            .allowsHitTesting(false)
                    }
                    TextField("", text: $git.inputText)
                        .textFieldStyle(.plain)
                        .panelFont(13)
                        .foregroundStyle(Ink.primary)
                        .focused($inputFocused)
                        .onSubmit { git.submitInput() }
                        .onAppear { DispatchQueue.main.async { inputFocused = true } }
                        .accessibilityLabel(input.prompt)
                }
                Button {
                    git.submitInput()
                } label: {
                    QuickPanelKeyCaps(keys: "↵", label: "submit")
                }
                .buttonStyle(.plain)
                Button {
                    git.cancelPrompt()
                } label: {
                    QuickPanelKeyCaps(keys: "esc", label: "cancel")
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 12)
            .frame(height: 32)
            .background(Capsule().fill(Ink.pane))
            .overlay(Capsule().strokeBorder(Ink.activeRule, lineWidth: 1))
        }
    }
}
