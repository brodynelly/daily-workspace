import AppKit
import SwiftUI

/// The Daily screen: notes on the left, the selected note on the right, and the composer underneath. Laid out like a
/// Raycast list with its detail: quiet section labels over 36 pt rows, a hairline, then the note as read.
@MainActor
struct QuickPanelDailyView: View {
    @ObservedObject var controller: QuickPanelController
    @ObservedObject var daily: QuickPanelDaily
    private typealias Ink = QuickPanelPascalSkin.Ink

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            if let reason = daily.unavailable, daily.entries.isEmpty {
                QuickPanelDailyMessage(symbol: "calendar.badge.exclamationmark", text: reason, tint: Ink.coral)
            } else {
                GeometryReader { geometry in
                    HStack(alignment: .top, spacing: 0) {
                        list
                            .frame(width: Self.listWidth(geometry.size.width))
                        QuickPanelHairline(vertical: true)
                            .padding(.leading, 8)
                        preview
                            .padding(.leading, PascalMetrics.edgeInset)
                    }
                }
                QuickPanelDailyComposer(controller: controller, daily: daily)
            }
        }
        .panelText(.callout)
        .task(id: selectionKey) { controller.loadDailyPreview() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Daily notes")
    }

    static func lines(_ text: String) -> [QuickPanelGitPreviewLine] {
        text.split(separator: "\n", omittingEmptySubsequences: false).prefix(5_000).enumerated()
            .map { .init(id: $0.offset, text: String($0.element)) }
    }

    /// The note list's share of the row: wide enough for a title and its path, the rest for the note.
    static func listWidth(_ available: CGFloat) -> CGFloat {
        min(max(240, available * 0.34), 380)
    }

    private var selectionKey: String {
        let rows = controller.rows
        let id = rows.indices.contains(controller.selectedIndex) ? rows[controller.selectedIndex].id : ""
        return "\(id)#\(daily.entries.count)"
    }

    private var previewTitle: String { controller.selectedDailyEntry?.title ?? "Note" }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(Date().formatted(.dateTime.weekday(.wide).day().month(.wide)))
                .panelText(.title)
                .foregroundStyle(Ink.title)
                .layoutPriority(1)
            Spacer(minLength: 8)
            if let status = daily.status {
                Text(status)
                    .panelText(.callout)
                    .foregroundStyle(daily.statusIsError ? Ink.coral : Ink.cyan)
            } else if let reason = daily.unavailable {
                Text(reason)
                    .panelText(.callout)
                    .foregroundStyle(Ink.coral)
            }
        }
        .lineLimit(1)
        .truncationMode(.middle)
    }

    private var list: some View {
        let rows = controller.rows
        let counts = Dictionary(rows.map { ($0.group, 1) }, uniquingKeysWith: +)
        let focused = !daily.isTyping && daily.review == nil
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                        if index == 0 || rows[index - 1].group != row.group {
                            QuickPanelSectionHeader(title: row.group, context: "\(counts[row.group] ?? 0)")
                                .padding(.horizontal, PascalMetrics.rowPadding)
                        }
                        QuickPanelDailyRow(
                            row: row,
                            selected: index == controller.selectedIndex,
                            focused: focused,
                            onSelect: { controller.selectResultFromPointer(index) },
                            onOpen: {
                                controller.selectResultFromPointer(index)
                                controller.openDailyEntryInNotes()
                            }
                        )
                        .id(row.id)
                    }
                }
                .padding(.bottom, 4)
            }
            .scrollIndicators(.never)
            .onChange(of: controller.selectedIndex) { _, index in
                guard rows.indices.contains(index) else { return }
                proxy.scrollTo(rows[index].id)
            }
            .overlay(alignment: .topLeading) {
                if rows.isEmpty {
                    Text(controller.query.isEmpty ? "No daily or inbox notes yet." : "No matching notes.")
                        .panelText(.body)
                        .foregroundStyle(Ink.secondary)
                        .padding(.horizontal, PascalMetrics.rowPadding)
                        .padding(.top, 10)
                }
            }
        }
    }

    private var preview: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(previewTitle)
                    .panelText(.headline)
                    .foregroundStyle(Ink.title)
                    .layoutPriority(1)
                if let path = daily.previewPath {
                    Text(verbatim: path)
                        .panelText(.codeSmall)
                        .foregroundStyle(Ink.tertiary)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 0)
            }
            .lineLimit(1)
            .padding(.top, 10)
            if let text = daily.preview {
                QuickPanelDailyNoteLines(lines: Self.lines(text), scroll: daily.previewScroll)
            } else {
                QuickPanelDailyMessage(symbol: "doc.text", text: daily.previewNote ?? "", tint: Ink.tertiary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// A centred empty or unavailable state: a light symbol over one line of text.
private struct QuickPanelDailyMessage: View {
    let symbol: String
    let text: String
    let tint: Color
    private typealias Ink = QuickPanelPascalSkin.Ink

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: symbol)
                .panelIcon(.hero)
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            Text(text)
                .panelText(.subtitle)
                .foregroundStyle(Ink.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 360)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The selected note's text exactly as read, set like a Markdown preview: headings stand out; front matter, quotes
/// and done items recede; fenced code stays monospaced. Scrolled by `scroll` (a line index).
private struct QuickPanelDailyNoteLines: View {
    let lines: [QuickPanelGitPreviewLine]
    let scroll: Int
    private typealias Ink = QuickPanelPascalSkin.Ink

    enum Style { case heading, prose, quiet, code }

    /// One style per line. Front matter is the block between a first-line `---` and the next one.
    static func styles(_ lines: [QuickPanelGitPreviewLine]) -> [Style] {
        var styles: [Style] = []
        styles.reserveCapacity(lines.count)
        var inFrontMatter = lines.first?.text.trimmingCharacters(in: .whitespaces) == "---"
        var inFence = false
        for (index, line) in lines.enumerated() {
            let trimmed = line.text.trimmingCharacters(in: .whitespaces)
            if inFrontMatter {
                styles.append(.quiet)
                if index > 0 && trimmed == "---" { inFrontMatter = false }
            } else if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                inFence.toggle()
                styles.append(.code)
            } else if inFence {
                styles.append(.code)
            } else if trimmed.hasPrefix("#") {
                styles.append(.heading)
            } else if trimmed == "---" || trimmed.hasPrefix(">") || trimmed.hasPrefix("- [x]")
                || trimmed.hasPrefix("- [X]")
            {
                styles.append(.quiet)
            } else {
                styles.append(.prose)
            }
        }
        return styles
    }

    var body: some View {
        let styles = Self.styles(lines)
        ScrollViewReader { proxy in
            ScrollView([.vertical]) {
                LazyVStack(alignment: .leading, spacing: 3) {
                    ForEach(lines) { line in
                        styled(line, styles.indices.contains(line.id) ? styles[line.id] : .prose)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .id(line.id)
                    }
                }
                .padding(.bottom, 8)
                .textSelection(.enabled)
            }
            .onChange(of: scroll) { _, line in proxy.scrollTo(line, anchor: .top) }
        }
    }

    @ViewBuilder
    private func styled(_ line: QuickPanelGitPreviewLine, _ style: Style) -> some View {
        let text = Text(verbatim: line.text.isEmpty ? " " : line.text)
        switch style {
        case .heading:
            text.panelText(.headline).foregroundStyle(Ink.title).padding(.top, 4)
        case .prose:
            text.panelText(.subtitle).foregroundStyle(Ink.primary)
        case .quiet:
            text.panelText(.subtitle).foregroundStyle(Ink.tertiary)
        case .code:
            // Wraps like prose: the preview scrolls only vertically, so no part of a long line is hidden.
            text.panelText(.code).foregroundStyle(Ink.secondary)
        }
    }
}

@MainActor
private struct QuickPanelDailyRow: View {
    let row: QuickPanelDataRow
    let selected: Bool
    let focused: Bool
    let onSelect: () -> Void
    let onOpen: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false
    @State private var lastTapTime: TimeInterval = 0
    private typealias Ink = QuickPanelPascalSkin.Ink

    private var missing: Bool { !row.badge.isEmpty }

    var body: some View {
        HStack(spacing: PascalMetrics.rowSpacing) {
            Image(systemName: row.group == "Inbox" ? "tray" : "calendar")
                .panelIcon(.inline)
                .foregroundStyle(selected ? Ink.primary : Ink.secondary)
                .frame(width: 16)
                .accessibilityHidden(true)
            Text(row.title)
                .panelText(.body)
                .foregroundStyle(missing ? Ink.secondary : (selected ? Ink.title : Ink.primary))
                .layoutPriority(1)
            if !row.detail.isEmpty {
                Text(verbatim: row.detail)
                    .panelText(.subtitle)
                    .foregroundStyle(Ink.secondary)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 4)
            if missing {
                QuickPanelBadgePill(text: row.badge, tint: Ink.coral, background: Ink.coralSoft)
            }
        }
        .lineLimit(1)
        .padding(.horizontal, PascalMetrics.rowPadding)
        .frame(maxWidth: .infinity, minHeight: PascalMetrics.rowHeight, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: PascalMetrics.rowCornerRadius, style: .continuous)
                .fill(
                    selected
                        ? (focused ? Ink.selection : Ink.selection.opacity(0.5)) : (hovered ? Ink.hover : .clear))
        )
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        .onTapGesture { handleTap() }
        .help(row.detail)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityAction { onOpen() }
        .animation(reduceMotion ? nil : PascalMetrics.motion, value: selected)
        .animation(reduceMotion ? nil : PascalMetrics.motion, value: hovered)
    }

    private func handleTap() {
        let now = ProcessInfo.processInfo.systemUptime
        let clickCount = NSApp.currentEvent?.type == .leftMouseUp ? (NSApp.currentEvent?.clickCount ?? 0) : 0
        if lastTapTime > 0 && (clickCount >= 2 || now - lastTapTime <= NSEvent.doubleClickInterval) {
            lastTapTime = 0
            onOpen()
        } else {
            lastTapTime = now
            onSelect()
        }
    }
}
