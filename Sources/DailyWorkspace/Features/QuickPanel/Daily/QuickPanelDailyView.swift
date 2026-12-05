import SwiftUI

/// The Daily screen: notes on the left, the selected note on the right, and the composer underneath.
@MainActor
struct QuickPanelDailyView: View {
    @ObservedObject var controller: QuickPanelController
    @ObservedObject var daily: QuickPanelDaily
    @FocusState private var focus: Field?
    private typealias Ink = QuickPanelPascalSkin.Ink

    private enum Field { case title, body }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            if let reason = daily.unavailable, daily.entries.isEmpty {
                Text(reason).foregroundStyle(Ink.coral).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                GeometryReader { geometry in
                    HStack(alignment: .top, spacing: 8) {
                        QuickPanelFrameBox(title: "Notes", trailing: "\(controller.rows.count)", active: true) {
                            list
                        }
                        .frame(width: max(220, geometry.size.width * 0.32))
                        QuickPanelFrameBox(title: previewTitle, trailing: daily.previewPath ?? "") {
                            if let text = daily.preview {
                                QuickPanelDiffLines(
                                    lines: Self.lines(text), scroll: daily.previewScroll, plain: true)
                            } else {
                                Text(daily.previewNote ?? "").foregroundStyle(Ink.meta)
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                            }
                        }
                    }
                    .padding(.top, 7)
                }
                composer
            }
        }
        .panelFont(11)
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
            Text(Date().formatted(.dateTime.weekday(.wide).day().month(.wide))).foregroundStyle(Ink.title)
            if let path = daily.todayPath { Text(path).foregroundStyle(Ink.meta) }
            Spacer(minLength: 8)
            if let status = daily.status {
                Text(status).foregroundStyle(daily.statusIsError ? Ink.coral : Ink.cyan)
            }
        }
        .lineLimit(1)
        .truncationMode(.middle)
    }

    private var list: some View {
        let rows = controller.rows
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                        if index == 0 || rows[index - 1].group != row.group {
                            Text(row.group).foregroundStyle(Ink.gold).padding(.top, index == 0 ? 0 : 6)
                        }
                        HStack(spacing: 6) {
                            Text("  " + row.title).foregroundStyle(row.badge.isEmpty ? Ink.primary : Ink.meta)
                            Spacer(minLength: 4)
                            if !row.badge.isEmpty { Text(row.badge).foregroundStyle(Ink.coral) }
                        }
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, minHeight: 17, alignment: .leading)
                        .background(index == controller.selectedIndex ? Ink.selection : .clear)
                        .contentShape(Rectangle())
                        .onTapGesture { controller.selectResultFromPointer(index) }
                        .id(row.id)
                    }
                }
            }
            .onChange(of: controller.selectedIndex) { _, index in
                guard rows.indices.contains(index) else { return }
                proxy.scrollTo(rows[index].id)
            }
        }
    }

    @ViewBuilder
    private var composer: some View {
        if let review = daily.review {
            QuickPanelFrameBox(title: "Review · \(review.destination.title)", trailing: review.note, active: true) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(review.path).foregroundStyle(Ink.title)
                    ForEach(Self.lines(review.added).prefix(9)) {
                        Text("+ \($0.text)").foregroundStyle(Ink.cyan).lineLimit(1)
                    }
                    Text("y or ↵ saves exactly this · n or esc goes back to editing").foregroundStyle(Ink.notice)
                }
            }
            .frame(height: 190)
        } else if let destination = daily.composing {
            QuickPanelFrameBox(title: destination.title, active: true) {
                VStack(alignment: .leading, spacing: 6) {
                    if destination == .fleeting {
                        field("Title", text: $daily.title, field: .title, vertical: false)
                    } else if let section = daily.section {
                        HStack(spacing: 8) {
                            Text("Under >").foregroundStyle(Ink.title).frame(width: 54, alignment: .trailing)
                            Text(section == QuickPanelDaily.endOfNote ? section : "## \(section)")
                                .foregroundStyle(Ink.cyan)
                            Text("tab changes · \(daily.sections.count) places").foregroundStyle(Ink.meta)
                        }
                    }
                    field(destination == .fleeting ? "Note" : "Line", text: $daily.body, field: .body, vertical: true)
                }
            }
            .frame(height: destination == .fleeting || daily.section != nil ? 120 : 92)
            .onAppear(perform: syncFocus)
            .onChange(of: daily.editingTitle) { _, _ in syncFocus() }
        } else {
            HStack(spacing: 14) {
                hint("a", "add to today's note (tab picks the section)")
                hint("f", "new fleeting note in 00-inbox")
            }
            .frame(height: 22)
        }
    }

    private func field(_ label: String, text: Binding<String>, field: Field, vertical: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("\(label) >").foregroundStyle(Ink.title).frame(width: 54, alignment: .trailing)
            TextField(label, text: text, axis: vertical ? .vertical : .horizontal)
                .textFieldStyle(.plain)
                .lineLimit(vertical ? 1...4 : 1...1)
                .focused($focus, equals: field)
                .accessibilityLabel(label)
        }
    }

    private func hint(_ key: String, _ label: String) -> some View {
        (Text(key).foregroundStyle(Ink.title) + Text(" \(label)").foregroundStyle(Ink.meta)).lineLimit(1)
    }

    private func syncFocus() {
        let wanted: Field = daily.composing == .fleeting && daily.editingTitle ? .title : .body
        DispatchQueue.main.async { focus = wanted }
    }
}
