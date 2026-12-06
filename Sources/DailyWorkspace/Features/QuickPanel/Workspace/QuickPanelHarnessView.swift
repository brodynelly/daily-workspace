import SwiftUI

/// The workspace page's Harness tab: agent configuration files grouped by root, beside the selected file in SF Mono,
/// rendered when it is Markdown (or its editor). Keys are in `QuickPanelWorkspaceTabs`.
@MainActor
struct QuickPanelHarnessView: View {
    @ObservedObject var harness: QuickPanelHarness
    var onPointerInteract: (() -> Void)?
    @FocusState private var editorFocused: Bool
    @FocusState private var filterFocused: Bool
    private typealias Ink = QuickPanelPascalSkin.Ink

    var body: some View {
        VStack(alignment: .leading, spacing: PascalMetrics.cardSpacing) {
            GeometryReader { geometry in
                HStack(alignment: .top, spacing: PascalMetrics.cardSpacing) {
                    QuickPanelFrameBox(
                        title: "Agent config",
                        trailing: harness.loading ? "Scanning…" : "\(harness.visibleFiles.count)",
                        active: !harness.editing, flush: true
                    ) {
                        VStack(alignment: .leading, spacing: 4) {
                            if harness.filtering || !harness.filter.isEmpty {
                                filterField.disabled(harness.editing).padding(.horizontal, 4)
                            }
                            fileList
                        }
                    }
                    .frame(width: max(260, geometry.size.width * 0.36))
                    QuickPanelFrameBox(title: contentTitle, trailing: contentTrailing, active: harness.editing) {
                        contentView
                    }
                }
            }
            if let notice = harness.notice {
                HStack(spacing: 8) {
                    if harness.noticeIsError {
                        QuickPanelStatusDot(status: "attention")
                    }
                    Text(notice)
                        .panelText(.callout)
                        .foregroundStyle(harness.noticeIsError ? Ink.coral : Ink.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
        }
        .panelText(.callout)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Agent harness")
    }

    private var contentTitle: String { harness.selectedFile.map { $0.name } ?? "File" }

    private var contentTrailing: String {
        guard let file = harness.selectedFile else { return "" }
        if harness.editing { return harness.isDirty ? "Editing · modified" : "Editing" }
        if !file.editable { return "Read-only" }
        return file.size >= 1024 ? "\(file.size / 1024) KB" : "\(file.size) B"
    }

    private var filterField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .panelIcon(.small)
                .foregroundStyle(harness.filtering ? Ink.primary : Ink.tertiary)
            ZStack(alignment: .leading) {
                if harness.filter.isEmpty {
                    Text("Filter")
                        .panelText(.subtitle)
                        .foregroundStyle(Ink.tertiary)
                        .lineLimit(1)
                        .allowsHitTesting(false)
                }
                TextField("", text: Binding(get: { harness.filter }, set: harness.setFilter))
                    .textFieldStyle(.plain)
                    .panelText(.subtitle)
                    .foregroundStyle(Ink.primary)
                    .focused($filterFocused)
                    .disabled(!harness.filtering)
                    .accessibilityLabel("Filter harness files")
            }
            if !harness.filter.isEmpty {
                Button {
                    onPointerInteract?()
                    harness.setFilter("")
                    harness.filtering = false
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .panelIcon(.small)
                        .foregroundStyle(Ink.tertiary)
                }
                .buttonStyle(.plain)
                .help("Clear filter")
                .accessibilityLabel("Clear harness filter")
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 28)
        .background(
            RoundedRectangle(cornerRadius: PascalMetrics.controlCornerRadius, style: .continuous).fill(Ink.hover)
        )
        .overlay(
            RoundedRectangle(cornerRadius: PascalMetrics.controlCornerRadius, style: .continuous)
                .strokeBorder(harness.filtering ? Ink.activeRule : Ink.subtleRule, lineWidth: 0.5)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            onPointerInteract?()
            if !harness.filtering { harness.filtering = true }
        }
        .onAppear { DispatchQueue.main.async { filterFocused = harness.filtering } }
        .onChange(of: harness.filtering) { _, on in
            DispatchQueue.main.async { filterFocused = on }
        }
    }

    private var fileList: some View {
        let files = harness.visibleFiles
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(files.enumerated()), id: \.element.id) { index, file in
                        if index == 0 || files[index - 1].group != file.group {
                            QuickPanelSectionHeader(
                                title: file.group, context: "\(files[index...].prefix { $0.group == file.group }.count)"
                            )
                            .padding(.horizontal, 8)
                        }
                        fileRow(file, selected: index == harness.selected)
                            .onTapGesture {
                                onPointerInteract?()
                                if harness.filtering { harness.filtering = false }
                                harness.select(index)
                            }
                            .id(file.id)
                    }
                }
            }
            .onChange(of: harness.selected) { _, index in
                guard files.indices.contains(index) else { return }
                proxy.scrollTo(files[index].id)
            }
            .overlay {
                if files.isEmpty {
                    Text(emptyText).panelText(.callout).foregroundStyle(Ink.tertiary)
                }
            }
        }
    }

    /// A 32 pt row: the file name, its folder within the group, and a lock on read-only files.
    private func fileRow(_ file: QuickPanelHarnessFile, selected: Bool) -> some View {
        let folder = (file.name as NSString).deletingLastPathComponent
        return HStack(spacing: 8) {
            Text((file.name as NSString).lastPathComponent)
                .panelText(.body)
                .foregroundStyle(file.editable ? Ink.primary : Ink.secondary)
                .layoutPriority(1)
            Text(folder)
                .panelText(.subtitle)
                .foregroundStyle(Ink.tertiary)
                .truncationMode(.middle)
            Spacer(minLength: 0)
            if !file.editable {
                Image(systemName: "lock")
                    .panelIcon(.small)
                    .foregroundStyle(Ink.tertiary)
                    .accessibilityLabel("Read-only")
            }
        }
        .lineLimit(1)
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, minHeight: PascalMetrics.playlistRowHeight, alignment: .leading)
        .pascalSelection(selected)
        .contentShape(Rectangle())
    }

    private var emptyText: String {
        harness.loading ? "Scanning…" : harness.filter.isEmpty ? "No agent configuration" : "No matches"
    }

    @ViewBuilder
    private var contentView: some View {
        if harness.editing {
            VStack(alignment: .leading, spacing: 8) {
                TextEditor(text: $harness.buffer)
                    .panelText(.code)
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .background(
                        RoundedRectangle(cornerRadius: PascalMetrics.rowCornerRadius, style: .continuous)
                            .fill(Ink.pane)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: PascalMetrics.rowCornerRadius, style: .continuous)
                            .strokeBorder(Ink.activeRule, lineWidth: 0.5)
                    )
                    .foregroundStyle(Ink.primary)
                    .focused($editorFocused)
                    .onAppear { DispatchQueue.main.async { editorFocused = true } }
                    .accessibilityLabel("Edit \(contentTitle)")
                HStack(spacing: 12) {
                    button("⌘S", "Save") { harness.save() }
                    button("esc", harness.confirmDiscard ? "Discard" : (harness.isDirty ? "Cancel" : "Done")) {
                        harness.escapeEdit()
                    }
                    Spacer(minLength: 0)
                }
            }
        } else if let content = harness.content {
            VStack(alignment: .leading, spacing: 8) {
                if let file = harness.selectedFile, QuickPanelMarkdownFile.isMarkdown(file.id) {
                    QuickPanelMarkdownDocumentView(text: content, scroll: harness.previewScroll)
                } else {
                    QuickPanelDiffLines(
                        lines: content.split(separator: "\n", omittingEmptySubsequences: false).prefix(5_000)
                            .enumerated().map { .init(id: $0.offset, text: String($0.element)) },
                        scroll: harness.previewScroll, plain: true)
                }
                HStack(spacing: 12) {
                    if harness.selectedFile?.editable == true {
                        button("e", "Edit") { harness.beginEdit() }
                    }
                    button("o", "Open") { harness.openSelectedExternally() }
                    button("y", "Copy path") { harness.copySelectedPath() }
                    Spacer(minLength: 0)
                }
            }
        } else {
            Text(harness.contentNote ?? "")
                .panelText(.subtitle)
                .foregroundStyle(Ink.tertiary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func button(_ keys: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button {
            onPointerInteract?()
            action()
        } label: {
            QuickPanelKeyCaps(keys: keys, label: label)
        }
        .buttonStyle(.plain)
    }
}
