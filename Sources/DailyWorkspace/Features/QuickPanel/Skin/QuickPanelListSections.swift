import SwiftUI

/// Where a result list draws headings. A source (Agents, Files, Projects, Sessions) gets a heading where its rows
/// start; a row with a `section` also gets a directory subheading where its directory starts. On a grouped source's
/// own route (Agents, Files, Projects) the subheadings stand alone; on Home, where sources share one list, the
/// source heading sits above them. The list view and paging both read this, so a page jump moves past exactly the
/// headings that are drawn.
enum QuickPanelListSections {
    enum Kind: Equatable { case source, directory }

    struct Heading: Equatable {
        let kind: Kind
        /// The rows the heading covers, for its count.
        let rows: Range<Int>
    }

    /// The headings above the row at `index`, outermost first. `sourceKey` is the controller's `resultSectionKey`.
    static func headings(
        in rows: [QuickPanelDataRow], at index: Int, nested: Bool, sourceKey: (QuickPanelDataRow) -> String
    ) -> [Heading] {
        guard rows.indices.contains(index) else { return [] }
        let row = rows[index]
        let source = sourceKey(row)
        let directory = directoryKey(row)
        let previous = index > 0 ? rows[index - 1] : nil
        let startsSource = previous.map { sourceKey($0) != source } ?? true
        let previousDirectory = previous.flatMap(directoryKey)
        func run(while same: (QuickPanelDataRow) -> Bool) -> Range<Int> {
            index..<(rows[index...].firstIndex { !same($0) } ?? rows.count)
        }
        var headings: [Heading] = []
        if startsSource {
            // A notice first in a grouped source (the agent store's state) keeps its source's heading.
            if nested || directory == nil {
                headings.append(.init(kind: .source, rows: run { sourceKey($0) == source }))
            }
        } else if directory == nil, previousDirectory != nil {
            // A row after a subheading with none of its own (a typed directory) gets its source's heading back.
            headings.append(.init(kind: .source, rows: run { sourceKey($0) == source && directoryKey($0) == nil }))
        }
        if let directory, startsSource || previousDirectory != directory {
            headings.append(
                .init(kind: .directory, rows: run { sourceKey($0) == source && directoryKey($0) == directory }))
        }
        return headings
    }

    /// The height a stack of `count` headings adds above a row: each one's label height, and the gap above the stack.
    static func height(of count: Int) -> CGFloat {
        count == 0 ? 0 : CGFloat(count) * PascalMetrics.sectionHeight + PascalMetrics.sectionSpacing
    }

    private static func directoryKey(_ row: QuickPanelDataRow) -> [String]? {
        row.section.isEmpty ? nil : [row.section, row.sectionDetail]
    }
}

/// One heading as drawn: a source's (`Agents  3 sessions`) or a directory's (`daily-workspace  ~/github/misc  3`).
struct QuickPanelListHeading: Equatable {
    let kind: QuickPanelListSections.Kind
    let title: String
    var context = ""
    /// A directory subheading's row count, drawn trailing.
    var count = ""
    /// The count as VoiceOver reads it, with its unit (`2 sessions`, `1 file`).
    var spokenCount = ""
}

/// The headings above one row, stacked with no gap between them.
struct QuickPanelListHeadings: View {
    let headings: [QuickPanelListHeading]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(headings.enumerated()), id: \.offset) { _, heading in
                switch heading.kind {
                case .source: QuickPanelSectionHeader(title: heading.title, context: heading.context)
                case .directory:
                    QuickPanelDirectoryHeader(
                        title: heading.title, context: heading.context, count: heading.count,
                        spokenCount: heading.spokenCount)
                }
            }
        }
    }
}

/// A directory subheading: a folder glyph, the directory's name, its short parent path in tertiary and its row count
/// trailing. It is as tall as a section label, so paging counts the two alike.
struct QuickPanelDirectoryHeader: View {
    let title: String
    var context = ""
    var count = ""
    var spokenCount = ""

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "folder")
                .panelIcon(.small)
                .foregroundStyle(PascalInk.tertiary)
                .accessibilityHidden(true)
            // A folder path (Files, Projects) keeps both ends when it truncates.
            Text(title)
                .panelText(.section)
                .foregroundStyle(PascalInk.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .layoutPriority(1)
            if !context.isEmpty {
                Text(context)
                    .panelText(.section, weight: .regular)
                    .foregroundStyle(PascalInk.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 8)
            if !count.isEmpty {
                Text(count)
                    .panelText(.section, weight: .regular)
                    .monospacedDigit()
                    .foregroundStyle(PascalInk.tertiary)
            }
        }
        .padding(.bottom, 6)
        .frame(height: PascalMetrics.sectionHeight, alignment: .bottomLeading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            [title, context, spokenCount.isEmpty ? count : spokenCount].filter { !$0.isEmpty }
                .joined(separator: ", ")
        )
        .accessibilityAddTraits(.isHeader)
    }
}

extension QuickPanelPascalSkin {
    /// The headings drawn above the row at `index`, outermost first.
    func sectionHeadings(in rows: [QuickPanelDataRow], at index: Int) -> [QuickPanelListHeading] {
        controller.resultHeadings(in: rows, at: index).map { heading in
            let row = rows[index]
            switch heading.kind {
            case .directory:
                let count = heading.rows.count
                let unit = ["Agents": "session", "Files": "file", "Projects": "project"][row.group] ?? "item"
                return .init(
                    kind: .directory, title: row.section, context: row.sectionDetail, count: "\(count)",
                    spokenCount: "\(count) \(unit)\(count == 1 ? "" : "s")")
            case .source:
                return sourceHeading(for: row, covering: rows[heading.rows])
            }
        }
    }

    private func sourceHeading(
        for row: QuickPanelDataRow, covering group: ArraySlice<QuickPanelDataRow>
    ) -> QuickPanelListHeading {
        func heading(_ title: String, _ context: String = "") -> QuickPanelListHeading {
            .init(kind: .source, title: title, context: context)
        }
        let mainList = controller.sessionPage == nil && controller.workspacePath == nil
        // Agents (and Home's Agents section) count sessions and runs, not the notices beside them.
        let countsSessions =
            mainList && (route == .agents || (route == .home && row.group == QuickPanelAgentSessionRows.group))
        let count = countsSessions ? group.filter(\.isAgentOrRun).count : group.count
        if music {
            return heading(
                controller.music.selectedPlaylist?.name ?? "Tracks", "\(count) track\(count == 1 ? "" : "s")")
        }
        if route == .shortcuts {
            if controller.shortcutTool != nil { return heading(controller.resultSectionKey(for: row)) }
            if let slashRange = row.detail.range(of: " / ") {
                let toolName = String(row.detail[..<slashRange.lowerBound])
                return heading(toolName, "\(count) match\(count == 1 ? "" : "es")")
            }
            return heading(row.group)
        }
        if route == .attention {
            if row.id == "attention-status" { return heading(row.group) }
            return heading(row.group, row.group == "Not reporting" ? "\(count)" : "\(count) waiting")
        }
        if countsSessions {
            guard count > 0 else { return heading(row.group) }
            let unit = row.group == QuickPanelAgentSessionRows.group ? "session" : "run"
            return heading(row.group, "\(count) \(unit)\(count == 1 ? "" : "s")")
        }
        return heading(row.group, count > 0 ? "\(count)" : "")
    }
}
