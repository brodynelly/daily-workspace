import SwiftUI

@MainActor
struct QuickPanelHarnessView: View {
    @ObservedObject var harness: QuickPanelHarness
    var onPointerInteract: (() -> Void)?
    @FocusState private var editorFocused: Bool
    @FocusState private var filterFocused: Bool
    private typealias Ink = QuickPanelPascalSkin.Ink

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            GeometryReader { geometry in
                HStack(alignment: .top, spacing: 12) {
                    QuickPanelFrameBox(
                        title: "Agent config", trailing: harness.loading ? "scanning" : "\(harness.visibleFiles.count)",
                        active: !harness.editing
                    ) {
                        VStack(alignment: .leading, spacing: 6) {
                            if harness.filtering || !harness.filter.isEmpty { filterField.disabled(harness.editing) }
                            fileList
                        }
                    }
                    .frame(width: max(240, geometry.size.width * 0.36))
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
                        .panelFont(12)
                        .foregroundStyle(harness.noticeIsError ? Ink.coral : Ink.cyan)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
        }
        .panelFont(12)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Agent harness")
    }

    private var contentTitle: String { harness.selectedFile.map { $0.name } ?? "File" }

    private var contentTrailing: String {
        guard let file = harness.selectedFile else { return "" }
        if harness.editing { return harness.isDirty ? "editing · modified" : "editing" }
        if !file.editable { return "read-only" }
        return file.size >= 1024 ? "\(file.size / 1024) KB" : "\(file.size) B"
    }

    private var filterField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11))
                .foregroundStyle(harness.filtering ? Ink.primary : Ink.inactiveTitle)
            ZStack(alignment: .leading) {
                if harness.filter.isEmpty {
                    Text("filter")
                        .panelFont(12.5)
                        .foregroundStyle(Ink.empty)
                        .lineLimit(1)
                        .allowsHitTesting(false)
                }
                TextField("", text: Binding(get: { harness.filter }, set: harness.setFilter))
                    .textFieldStyle(.plain)
                    .panelFont(12.5)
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
                        .font(.system(size: 11.5))
                        .foregroundStyle(Ink.meta)
                }
                .buttonStyle(.plain)
                .help("Clear filter")
                .accessibilityLabel("Clear harness filter")
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 28)
        .background(Capsule().fill(Ink.pane))
        .overlay(Capsule().strokeBorder(harness.filtering ? Ink.activeRule : Ink.searchRule, lineWidth: 1))
        .contentShape(Capsule())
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
                LazyVStack(alignment: .leading, spacing: 1) {
                    ForEach(Array(files.enumerated()), id: \.element.id) { index, file in
                        if index == 0 || files[index - 1].group != file.group {
                            Text(file.group)
                                .panelFont(11, weight: .semibold)
                                .foregroundStyle(Ink.meta)
                                .padding(.horizontal, 6)
                                .padding(.top, index == 0 ? 2 : 10)
                                .padding(.bottom, 2)
                        }
                        Text(file.name)
                            .panelMonoFont(11.5)
                            .foregroundStyle(file.editable ? Ink.primary : Ink.context)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .padding(.horizontal, 8)
                            .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                            .pascalSelection(index == harness.selected)
                            .contentShape(Rectangle())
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
                    Text(emptyText).panelFont(12.5).foregroundStyle(Ink.empty)
                }
            }
        }
    }

    private var emptyText: String {
        harness.loading ? "Scanning…" : harness.filter.isEmpty ? "No agent configuration" : "No matches"
    }

    @ViewBuilder
    private var contentView: some View {
        if harness.editing {
            VStack(alignment: .leading, spacing: 8) {
                TextEditor(text: $harness.buffer)
                    .panelMonoFont(12)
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
                HStack(spacing: 10) {
                    Button {
                        onPointerInteract?()
                        harness.save()
                    } label: {
                        QuickPanelKeyCaps(keys: "⌘S", label: "save")
                    }
                    .buttonStyle(.plain)
                    Button {
                        onPointerInteract?()
                        harness.escapeEdit()
                    } label: {
                        QuickPanelKeyCaps(
                            keys: "esc",
                            label: harness.confirmDiscard ? "discard" : (harness.isDirty ? "cancel" : "done"))
                    }
                    .buttonStyle(.plain)
                    Spacer(minLength: 0)
                }
            }
        } else if let content = harness.content {
            VStack(alignment: .leading, spacing: 8) {
                QuickPanelDiffLines(
                    lines: content.split(separator: "\n", omittingEmptySubsequences: false).prefix(5_000).enumerated()
                        .map { .init(id: $0.offset, text: String($0.element)) },
                    scroll: harness.previewScroll, plain: true)
                HStack(spacing: 10) {
                    if harness.selectedFile?.editable == true {
                        Button {
                            onPointerInteract?()
                            harness.beginEdit()
                        } label: {
                            QuickPanelKeyCaps(keys: "e", label: "edit")
                        }
                        .buttonStyle(.plain)
                    }
                    Button {
                        onPointerInteract?()
                        harness.openSelectedExternally()
                    } label: {
                        QuickPanelKeyCaps(keys: "o", label: "open")
                    }
                    .buttonStyle(.plain)
                    Button {
                        onPointerInteract?()
                        harness.copySelectedPath()
                    } label: {
                        QuickPanelKeyCaps(keys: "y", label: "copy path")
                    }
                    .buttonStyle(.plain)
                    Spacer(minLength: 0)
                }
            }
        } else {
            Text(harness.contentNote ?? "")
                .panelFont(12.5)
                .foregroundStyle(Ink.empty)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
