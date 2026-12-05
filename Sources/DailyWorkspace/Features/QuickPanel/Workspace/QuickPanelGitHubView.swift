import SwiftUI

/// The workspace page's lazygit-style Git tab: a column of sections (files, branches, commits, stash) beside the
/// selected item's diff or log. The active section opens as a card of rows; the others fold to one-line bars that
/// name their selected item, so all four stay visible in the 560 pt panel. Keys are in `QuickPanelWorkspaceTabs`.
@MainActor
struct QuickPanelGitHubView: View {
    @ObservedObject var controller: QuickPanelController
    @ObservedObject var git: QuickPanelGitHub
    @FocusState private var inputFocused: Bool
    private typealias Ink = QuickPanelPascalSkin.Ink
    private static let rowHeight = PascalMetrics.playlistRowHeight

    var body: some View {
        VStack(alignment: .leading, spacing: PascalMetrics.cardSpacing) {
            if let reason = git.unavailable {
                VStack(spacing: 10) {
                    Image(systemName: "lock")
                        .panelIcon(.hero)
                        .foregroundStyle(Ink.tertiary)
                    Text(reason)
                        .panelText(.body)
                        .foregroundStyle(Ink.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                header
                GeometryReader { geometry in
                    HStack(alignment: .top, spacing: PascalMetrics.cardSpacing) {
                        sections
                            .frame(width: max(260, geometry.size.width * 0.4))
                        QuickPanelFrameBox(title: previewTitle, trailing: git.loading ? "Loading…" : "") {
                            QuickPanelDiffLines(lines: git.preview, scroll: git.previewScroll)
                        }
                    }
                }
                prompt
            }
        }
        .panelText(.callout)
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
        HStack(spacing: 8) {
            HStack(spacing: 4) {
                Image(systemName: "arrow.triangle.branch").panelIcon(.micro)
                Text(git.head.branch.isEmpty ? "…" : git.head.branch).panelText(.tag)
            }
            .foregroundStyle(Ink.title)
            .padding(.horizontal, 6)
            .frame(height: PascalMetrics.tagHeight)
            .background(
                RoundedRectangle(cornerRadius: PascalMetrics.tagCornerRadius, style: .continuous).fill(Ink.activePill)
            )
            .fixedSize()
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Branch \(git.head.branch)")
            Text(
                git.head.upstream.isEmpty
                    ? "No upstream (P pushes with -u)"
                    : "→ \(git.head.upstream)  ↑\(git.head.ahead) ↓\(git.head.behind)"
            )
            .panelText(.callout)
            .foregroundStyle(git.head.ahead + git.head.behind > 0 ? Ink.gold : Ink.secondary)
            .truncationMode(.middle)
            Spacer(minLength: 8)
            if let busy = git.busy {
                ProgressView().controlSize(.mini)
                Text(busy).panelText(.callout).foregroundStyle(Ink.cyan)
            } else if let notice = git.notice {
                Text(notice).panelText(.callout).foregroundStyle(git.noticeIsError ? Ink.coral : Ink.secondary)
            }
        }
        .lineLimit(1)
        .frame(height: PascalMetrics.controlSize)
    }

    // MARK: Sections

    private var sections: some View {
        VStack(spacing: 6) {
            ForEach(QuickPanelGitSection.allCases, id: \.self) { section in
                if git.section == section {
                    QuickPanelFrameBox(
                        title: section.title, trailing: "\(git.count(of: section))", active: true, flush: true
                    ) {
                        list(section)
                    }
                } else {
                    folded(section)
                }
            }
        }
    }

    /// An inactive section as one bar: its name, its selected item, its count. A click opens it.
    private func folded(_ section: QuickPanelGitSection) -> some View {
        HStack(spacing: 8) {
            Text(section.title)
                .panelText(.section)
                .foregroundStyle(Ink.secondary)
                .fixedSize()
            Text(summary(section))
                .panelText(.caption)
                .foregroundStyle(Ink.tertiary)
                .truncationMode(.middle)
            Spacer(minLength: 8)
            Text("\(git.count(of: section))")
                .monospacedDigit()
                .panelText(.caption)
                .foregroundStyle(Ink.tertiary)
        }
        .lineLimit(1)
        .padding(.horizontal, 12)
        .frame(height: Self.rowHeight)
        .background(
            RoundedRectangle(cornerRadius: PascalMetrics.cardCornerRadius, style: .continuous).fill(Ink.pane)
        )
        .overlay(
            RoundedRectangle(cornerRadius: PascalMetrics.cardCornerRadius, style: .continuous)
                .strokeBorder(Ink.subtleRule, lineWidth: 0.5)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            controller.focusedPane = "document"
            controller.pendingVimPrefix = nil
            git.section = section
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    /// The selected item of a folded section, so its place is visible without opening it.
    private func summary(_ section: QuickPanelGitSection) -> String {
        let index = git.selectedIndex(section)
        switch section {
        case .files: return git.files.indices.contains(index) ? git.files[index].path : ""
        case .branches: return git.branches.indices.contains(index) ? git.branches[index].name : ""
        case .commits: return git.commits.indices.contains(index) ? git.commits[index].subject : ""
        case .stash: return git.stashes.indices.contains(index) ? git.stashes[index].subject : ""
        }
    }

    @ViewBuilder
    private func list(_ section: QuickPanelGitSection) -> some View {
        let selected = git.selectedIndex(section)
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    switch section {
                    case .files:
                        ForEach(Array(git.files.enumerated()), id: \.element.id) { index, file in
                            row(index, selected: selected, in: section) { fileLabel(file) }
                        }
                    case .branches:
                        ForEach(Array(git.branches.enumerated()), id: \.element.id) { index, branch in
                            row(index, selected: selected, in: section) { branchLabel(branch) }
                        }
                    case .commits:
                        ForEach(Array(git.commits.enumerated()), id: \.element.id) { index, commit in
                            row(index, selected: selected, in: section) {
                                entryLabel(commit.hash, commit.subject, commit.age)
                            }
                        }
                    case .stash:
                        ForEach(Array(git.stashes.enumerated()), id: \.element.id) { index, stash in
                            row(index, selected: selected, in: section) {
                                entryLabel(stash.ref, stash.subject, stash.age)
                            }
                        }
                    }
                }
            }
            .onChange(of: selected, initial: true) { _, index in proxy.scrollTo(index) }
            .overlay {
                if git.count(of: section) == 0 {
                    Text(emptyText(section)).panelText(.callout).foregroundStyle(Ink.tertiary)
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
}

// MARK: Rows and prompt

extension QuickPanelGitHubView {
    /// Index and worktree status letters in signal colours, then the file name and its folder.
    @ViewBuilder
    private func fileLabel(_ file: QuickPanelGitFile) -> some View {
        (Text(String(file.index)).foregroundStyle(file.isConflict ? Ink.coral : Ink.cyan)
            + Text(String(file.worktree)).foregroundStyle(Ink.coral))
            .panelText(.codeSmall)
            .fixedSize()
        Text((file.path as NSString).lastPathComponent)
            .panelText(.body)
            .foregroundStyle(Ink.primary)
            .layoutPriority(1)
        let folder = (file.path as NSString).deletingLastPathComponent
        Text(file.originalPath.map { "from \($0)" } ?? folder)
            .panelText(.subtitle)
            .foregroundStyle(Ink.tertiary)
            .truncationMode(.middle)
        Spacer(minLength: 0)
    }

    private func branchLabel(_ branch: QuickPanelGitBranch) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark")
                .panelIcon(.micro)
                .foregroundStyle(Ink.cyan)
                .opacity(branch.isHead ? 1 : 0)
                .frame(width: 10)
                .accessibilityLabel(branch.isHead ? "Current branch" : "")
            Text(branch.name)
                .panelText(.body)
                .foregroundStyle(branch.isHead ? Ink.title : Ink.primary)
                .layoutPriority(1)
            Text(branch.upstream.isEmpty ? "" : "→ \(branch.upstream)")
                .panelText(.subtitle)
                .foregroundStyle(Ink.tertiary)
                .truncationMode(.middle)
            Spacer(minLength: 0)
            Text(branch.age).panelText(.callout).foregroundStyle(Ink.tertiary).fixedSize()
        }
    }

    /// A commit or stash: its hash or ref, its subject, its age.
    private func entryLabel(_ id: String, _ subject: String, _ age: String) -> some View {
        HStack(spacing: 8) {
            Text(id).panelText(.codeSmall).foregroundStyle(Ink.secondary).fixedSize()
            Text(subject).panelText(.body).foregroundStyle(Ink.primary).truncationMode(.tail)
            Spacer(minLength: 0)
            Text(age).panelText(.callout).foregroundStyle(Ink.tertiary).fixedSize()
        }
    }

    private func row<Label: View>(
        _ index: Int, selected: Int, in section: QuickPanelGitSection, @ViewBuilder label: () -> Label
    ) -> some View {
        HStack(spacing: 8) { label() }
            .lineLimit(1)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: Self.rowHeight, maxHeight: Self.rowHeight, alignment: .leading)
            .pascalSelection(index == selected)
            .contentShape(Rectangle())
            .onTapGesture {
                controller.focusedPane = "document"
                controller.pendingVimPrefix = nil
                git.select(index, in: section)
            }
            .id(index)
    }

    // MARK: Prompt

    @ViewBuilder
    private var prompt: some View {
        if let confirmation = git.confirmation {
            HStack(spacing: 8) {
                QuickPanelStatusDot(status: "attention")
                Text(confirmation.prompt)
                    .panelText(.callout, weight: .medium)
                    .foregroundStyle(Ink.title)
                    .truncationMode(.middle)
                    .layoutPriority(-1)
                Spacer(minLength: 8)
                promptButton("y", "Confirm") { git.confirm() }
                promptButton("n/esc", "Cancel") { git.cancelPrompt() }
            }
            .lineLimit(1)
            .padding(.horizontal, 12)
            .frame(height: PascalMetrics.rowHeight)
            .background(
                RoundedRectangle(cornerRadius: PascalMetrics.cardCornerRadius, style: .continuous).fill(Ink.coralSoft)
            )
            .overlay(
                RoundedRectangle(cornerRadius: PascalMetrics.cardCornerRadius, style: .continuous)
                    .strokeBorder(Ink.coral.opacity(0.35), lineWidth: 0.5)
            )
        } else if let input = git.input {
            HStack(spacing: 8) {
                Text(input.prompt).panelText(.callout, weight: .semibold).foregroundStyle(Ink.secondary)
                ZStack(alignment: .leading) {
                    if git.inputText.isEmpty {
                        Text(input == .commit ? "Summary of the staged changes" : "feature/name")
                            .panelText(.body)
                            .foregroundStyle(Ink.tertiary)
                            .lineLimit(1)
                            .allowsHitTesting(false)
                    }
                    TextField("", text: $git.inputText)
                        .textFieldStyle(.plain)
                        .panelText(.body)
                        .foregroundStyle(Ink.primary)
                        .focused($inputFocused)
                        .onSubmit { git.submitInput() }
                        .onAppear { DispatchQueue.main.async { inputFocused = true } }
                        .accessibilityLabel(input.prompt)
                }
                promptButton("↵", "Submit", focusesPage: false) { git.submitInput() }
                promptButton("esc", "Cancel", focusesPage: false) { git.cancelPrompt() }
            }
            .padding(.horizontal, 12)
            .frame(height: PascalMetrics.rowHeight)
            .background(
                RoundedRectangle(cornerRadius: PascalMetrics.cardCornerRadius, style: .continuous).fill(Ink.pane)
            )
            .overlay(
                RoundedRectangle(cornerRadius: PascalMetrics.cardCornerRadius, style: .continuous)
                    .strokeBorder(Ink.activeRule, lineWidth: 0.5)
            )
        }
    }

    /// A clickable key cap. Confirm and cancel also return keys to the page; the text field's buttons leave focus.
    private func promptButton(
        _ keys: String, _ label: String, focusesPage: Bool = true, action: @escaping () -> Void
    ) -> some View {
        Button {
            if focusesPage { controller.focusedPane = "document" }
            action()
        } label: {
            QuickPanelKeyCaps(keys: keys, label: label)
        }
        .buttonStyle(.plain)
    }
}
