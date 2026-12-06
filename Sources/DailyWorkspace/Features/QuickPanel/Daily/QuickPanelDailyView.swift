import AppKit
import SwiftUI

/// The Daily screen: notes on the left and the selected note, rendered as Markdown, on the right. Laid out like a
/// Raycast list with its detail: quiet section labels over 36 pt rows, a hairline, then the note as read. Notes are
/// edited in the popup note editor (`a`, `f`, Return).
@MainActor
struct QuickPanelDailyView: View {
    @ObservedObject var controller: QuickPanelController
    @ObservedObject var daily: QuickPanelDaily
    private typealias Ink = QuickPanelPascalSkin.Ink

    var body: some View {
        VStack(alignment: .leading, spacing: PascalMetrics.edgeInset) {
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
            }
        }
        .panelText(.callout)
        .task(id: selectionKey) { controller.loadDailyPreview(reload: false) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Daily notes")
    }

    /// The note list's share of the row: wide enough for a title and its path, the rest for the note.
    static func listWidth(_ available: CGFloat) -> CGFloat {
        min(max(240, available * 0.32), 360)
    }

    private var selectionKey: String {
        let rows = controller.rows
        let id = rows.indices.contains(controller.selectedIndex) ? rows[controller.selectedIndex].id : ""
        return "\(id)#\(daily.entries.count)"
    }

    private var previewTitle: String { controller.selectedDailyEntry?.title ?? "Note" }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: PascalMetrics.rowSpacing) {
            Text(Date().formatted(.dateTime.weekday(.wide).day().month(.wide)))
                .panelText(.title)
                .foregroundStyle(Ink.title)
                .layoutPriority(1)
            Spacer(minLength: 8)
            if let reason = daily.unavailable {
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
                            onSelect: { controller.selectResultFromPointer(index) },
                            onOpen: {
                                controller.selectResultFromPointer(index)
                                controller.editSelectedDailyEntry()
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
        VStack(alignment: .leading, spacing: PascalMetrics.cardSpacing) {
            VStack(alignment: .leading, spacing: 4) {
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
            }
            .lineLimit(1)
            .padding(.top, 10)
            if let text = daily.preview {
                QuickPanelMarkdownDocumentView(text: text, scroll: daily.previewScroll)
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
                        ? Ink.selection : (hovered ? Ink.hover : .clear))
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
