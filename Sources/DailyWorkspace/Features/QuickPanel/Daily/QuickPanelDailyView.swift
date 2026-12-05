import AppKit
import SwiftUI

/// The Daily screen: notes on the left, the selected note on the right, and the composer underneath.
@MainActor
struct QuickPanelDailyView: View {
    @ObservedObject var controller: QuickPanelController
    @ObservedObject var daily: QuickPanelDaily
    private typealias Ink = QuickPanelPascalSkin.Ink

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            if let reason = daily.unavailable, daily.entries.isEmpty {
                Text(reason)
                    .panelFont(13.5)
                    .foregroundStyle(Ink.coral)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                GeometryReader { geometry in
                    HStack(alignment: .top, spacing: 12) {
                        QuickPanelFrameBox(
                            title: "Notes",
                            trailing: "\(controller.rows.count)",
                            active: !daily.isTyping && daily.review == nil
                        ) {
                            list
                        }
                        .frame(width: max(220, geometry.size.width * 0.32))
                        QuickPanelFrameBox(title: previewTitle, trailing: daily.previewPath ?? "") {
                            if let text = daily.preview {
                                QuickPanelDiffLines(
                                    lines: Self.lines(text), scroll: daily.previewScroll, plain: true)
                            } else {
                                Text(daily.previewNote ?? "")
                                    .panelFont(12.5)
                                    .foregroundStyle(Ink.empty)
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                            }
                        }
                    }
                }
                QuickPanelDailyComposer(controller: controller, daily: daily)
            }
        }
        .panelFont(12)
        .task(id: selectionKey) { controller.loadDailyPreview() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Daily notes")
    }

    static func lines(_ text: String) -> [QuickPanelGitPreviewLine] {
        text.split(separator: "\n", omittingEmptySubsequences: false).prefix(5_000).enumerated()
            .map { .init(id: $0.offset, text: String($0.element)) }
    }

    private var selectionKey: String {
        let rows = controller.rows
        let id = rows.indices.contains(controller.selectedIndex) ? rows[controller.selectedIndex].id : ""
        return "\(id)#\(daily.entries.count)"
    }

    private var previewTitle: String { controller.selectedDailyEntry?.title ?? "Note" }

    private var header: some View {
        HStack(spacing: 10) {
            Text(Date().formatted(.dateTime.weekday(.wide).day().month(.wide)))
                .panelFont(14, weight: .semibold)
                .foregroundStyle(Ink.title)
            if let path = daily.todayPath {
                QuickPanelBadgePill(text: path)
            }
            Spacer(minLength: 8)
            if let status = daily.status {
                Text(status)
                    .panelFont(12)
                    .foregroundStyle(daily.statusIsError ? Ink.coral : Ink.cyan)
            } else if let reason = daily.unavailable {
                Text(reason)
                    .panelFont(12)
                    .foregroundStyle(Ink.coral)
            }
        }
        .lineLimit(1)
        .truncationMode(.middle)
    }

    private var list: some View {
        let rows = controller.rows
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                        if index == 0 || rows[index - 1].group != row.group {
                            Text(row.group)
                                .panelFont(11, weight: .semibold)
                                .foregroundStyle(Ink.meta)
                                .padding(.horizontal, 8)
                                .padding(.top, index == 0 ? 2 : 10)
                                .padding(.bottom, 2)
                        }
                        QuickPanelDailyRow(
                            row: row,
                            selected: index == controller.selectedIndex,
                            onSelect: { controller.selectResultFromPointer(index) },
                            onOpen: {
                                controller.selectResultFromPointer(index)
                                controller.openDailyEntryInNotes()
                            }
                        )
                        .id(row.id)
                    }
                }
            }
            .onChange(of: controller.selectedIndex) { _, index in
                guard rows.indices.contains(index) else { return }
                proxy.scrollTo(rows[index].id)
            }
            .overlay {
                if rows.isEmpty {
                    Text(controller.query.isEmpty ? "No daily or inbox notes yet." : "No matching notes.")
                        .panelFont(12)
                        .foregroundStyle(Ink.empty)
                        .padding(8)
                }
            }
        }
    }
}

@MainActor
private struct QuickPanelDailyRow: View {
    let row: QuickPanelDataRow
    let selected: Bool
    let onSelect: () -> Void
    let onOpen: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false
    @State private var lastTapTime: TimeInterval = 0
    private typealias Ink = QuickPanelPascalSkin.Ink

    var body: some View {
        HStack(spacing: 6) {
            Text(row.title)
                .panelFont(12.5)
                .foregroundStyle(row.badge.isEmpty ? Ink.primary : Ink.meta)
            Spacer(minLength: 4)
            if !row.badge.isEmpty {
                QuickPanelBadgePill(text: row.badge, tint: Ink.coral, background: Ink.coral.opacity(0.14))
            }
        }
        .lineLimit(1)
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: PascalMetrics.rowCornerRadius, style: .continuous)
                .fill(selected ? Ink.selection : (hovered ? Ink.pane : .clear))
        )
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        .onTapGesture { handleTap() }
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

@MainActor
private struct QuickPanelDailyComposer: View {
    @ObservedObject var controller: QuickPanelController
    @ObservedObject var daily: QuickPanelDaily
    @FocusState private var focus: Field?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private typealias Ink = QuickPanelPascalSkin.Ink

    private enum Field { case title, body }

    var body: some View {
        if let review = daily.review {
            reviewBox(review)
        } else if let destination = daily.composing {
            composingBox(destination)
        } else {
            idleHints
        }
    }

    private func reviewBox(_ review: QuickPanelDaily.Review) -> some View {
        QuickPanelFrameBox(title: "Review · \(review.destination.title)", trailing: review.note, active: true) {
            VStack(alignment: .leading, spacing: 6) {
                Text(review.path).panelMonoFont(11.5).foregroundStyle(Ink.title)
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(QuickPanelDailyView.lines(review.added)) { line in
                            Text("+ \(line.text)").panelMonoFont(11.5).foregroundStyle(Ink.cyan)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                HStack(spacing: 8) {
                    reviewPillButton("Save", accent: true) { controller.confirmDailyReview() }
                    reviewPillButton("Edit") { daily.cancel() }
                    Text("y or ↵ saves exactly this · n or esc goes back to editing")
                        .panelFont(11.5)
                        .foregroundStyle(Ink.notice)
                        .lineLimit(1)
                }
            }
        }
        .frame(height: 190)
    }

    private func composingBox(_ destination: QuickPanelDaily.Destination) -> some View {
        QuickPanelFrameBox(title: destination.title, active: true) {
            VStack(alignment: .leading, spacing: 8) {
                if destination == .fleeting {
                    field("Title", text: $daily.title, field: .title, vertical: false)
                } else if let section = daily.section {
                    HStack(spacing: 8) {
                        Text("Under")
                            .panelFont(12, weight: .medium)
                            .foregroundStyle(Ink.inactiveTitle)
                            .frame(width: 50, alignment: .trailing)
                        Button {
                            daily.cycleSection()
                        } label: {
                            QuickPanelBadgePill(
                                text: section == QuickPanelDaily.endOfNote ? section : "## \(section)",
                                tint: Ink.cyan
                            )
                        }
                        .buttonStyle(.plain)
                        .help("Click or press Tab to change section")
                        Text("tab changes · \(daily.sections.count) places")
                            .panelFont(11.5)
                            .foregroundStyle(Ink.meta)
                    }
                }
                field(destination == .fleeting ? "Note" : "Line", text: $daily.body, field: .body, vertical: true)
            }
        }
        .frame(height: destination == .fleeting || daily.section != nil ? 126 : 98)
        .onAppear(perform: syncFocus)
        .onChange(of: daily.composing) { _, _ in syncFocus() }
        .onChange(of: daily.editingTitle) { _, _ in syncFocus() }
        .onChange(of: focus) { _, newFocus in
            guard let newFocus else { return }
            if controller.focusedPane == "command" { controller.focusedPane = "document" }
            if daily.composing == .fleeting {
                let isTitle = newFocus == .title
                if daily.editingTitle != isTitle { daily.editingTitle = isTitle }
            }
        }
    }

    private var idleHints: some View {
        HStack(spacing: 16) {
            Button {
                if controller.focusedPane == "command" { controller.focusedPane = "document" }
                daily.begin(.today)
            } label: {
                QuickPanelKeyCaps(keys: "a", label: "Add to today's note (tab picks section)")
            }
            .buttonStyle(.plain)
            Button {
                if controller.focusedPane == "command" { controller.focusedPane = "document" }
                daily.begin(.fleeting)
            } label: {
                QuickPanelKeyCaps(keys: "f", label: "New fleeting note in 00-inbox")
            }
            .buttonStyle(.plain)
        }
        .frame(height: 24)
    }

    private func reviewPillButton(_ title: String, accent: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .panelFont(11.5, weight: .medium)
                .foregroundStyle(accent ? Ink.title : Ink.footer)
                .padding(.horizontal, 10)
                .padding(.vertical, 3)
                .background(Capsule().fill(accent ? Ink.activePill : Ink.header))
                .overlay(Capsule().strokeBorder(accent ? Ink.activeRule : Ink.subtleRule, lineWidth: 0.5))
        }
        .buttonStyle(.plain)
    }

    private func field(_ label: String, text: Binding<String>, field: Field, vertical: Bool) -> some View {
        let focused = focus == field
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label)
                .panelFont(12, weight: .medium)
                .foregroundStyle(Ink.inactiveTitle)
                .frame(width: 50, alignment: .trailing)
            TextField(label, text: text, axis: vertical ? .vertical : .horizontal)
                .textFieldStyle(.plain)
                .panelFont(13)
                .foregroundStyle(Ink.primary)
                .lineLimit(vertical ? 1...4 : 1...1)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: PascalMetrics.rowCornerRadius, style: .continuous)
                        .fill(Ink.pane)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: PascalMetrics.rowCornerRadius, style: .continuous)
                        .strokeBorder(focused ? Ink.activeRule : Ink.searchRule, lineWidth: focused ? 1 : 0.5)
                )
                .animation(reduceMotion ? nil : PascalMetrics.motion, value: focused)
                .focused($focus, equals: field)
                .accessibilityLabel(label)
        }
    }

    private func syncFocus() {
        if controller.focusedPane == "command" { controller.focusedPane = "document" }
        let wanted: Field = daily.composing == .fleeting && daily.editingTitle ? .title : .body
        DispatchQueue.main.async { focus = wanted }
    }
}
