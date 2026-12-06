import SwiftUI

/// Which of a turn's citations show as source chips under its answer, and what each chip is called.
///
/// Chips are every path the turn's lookups returned, and each record ID the answer itself mentions; the ones
/// the answer mentions come first. Record IDs it does not mention (an agenda's event IDs, a task list's rows)
/// stay in the lookups disclosure, where every citation is listed whole. Presentation only: nothing here
/// decides a status or what was read.
enum AnswerSources {
    struct Chip: Hashable, Identifiable {
        let citation: ToolCitation
        /// The human name: a note's file name without `.md`, with its folder when two chips share a name, or
        /// the record ID's short form. The whole identity is the chip's tooltip and accessibility value.
        let name: String

        var id: ToolCitation { citation }
    }

    /// Chips shown before "N more".
    static let collapsedLimit = 4

    static func chips(answer: String, citations: [ToolCitation]) -> [Chip] {
        let unique = ToolCitation.unique(citations)
        let mentioned = unique.filter { answer.contains($0.value) }
        let paths = unique.filter { $0.kind == .path && !mentioned.contains($0) }
        let shown = mentioned + paths
        let pathValues = shown.filter { $0.kind == .path }.map(\.value)
        return shown.map { citation in
            switch citation.kind {
            case .path: return Chip(citation: citation, name: name(forPath: citation.value, among: pathValues))
            case .record: return Chip(citation: citation, name: ShortId.shortForm(citation.value))
            }
        }
    }

    /// A path's file name (`.md` dropped), or its last two components when another shown path has the same name.
    static func name(forPath path: String, among paths: [String]) -> String {
        let name = fileName(path)
        let clashes = paths.contains { $0 != path && fileName($0) == name }
        guard clashes else { return name }
        let components = path.split(separator: "/")
        guard components.count >= 2 else { return name }
        return "\(components[components.count - 2])/\(name)"
    }

    private static func fileName(_ path: String) -> String {
        let last = path.split(separator: "/").last.map(String.init) ?? path
        if last.lowercased().hasSuffix(".md"), last.count > 3 { return String(last.dropLast(3)) }
        return last
    }
}

/// The sources under an answer as compact chips: a note opens in Notes, a record ID copies. Up to
/// `AnswerSources.collapsedLimit`, then "N more" shows the rest.
struct AnswerSourceChips: View {
    let chips: [AnswerSources.Chip]

    @State private var showingAll = false

    var body: some View {
        let limit = AnswerSources.collapsedLimit
        let shown = showingAll || chips.count <= limit + 1 ? chips : Array(chips.prefix(limit))
        SourceChipFlow(spacing: Space.s1Half) {
            ForEach(shown) { SourceChip(chip: $0) }
            if shown.count < chips.count {
                Button("\(chips.count - shown.count) more") { showingAll = true }
                    .buttonStyle(.workspace(.quiet, size: .small))
                    .help("Show every source this answer read")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Sources")
    }
}

/// One source: a note (opens in Notes when it is Markdown) or a record ID (one click copies it, as `ShortId`).
struct SourceChip: View {
    let chip: AnswerSources.Chip

    @EnvironmentObject private var model: AppModel
    @State private var hovered = false

    var body: some View {
        switch chip.citation.kind {
        case .record:
            ShortId(chip.citation.value, kind: "record ID")
        case .path:
            if CitationRow.opensInNotes(chip.citation.value) {
                Button {
                    model.openNote(chip.citation.value)
                } label: {
                    label
                }
                .buttonStyle(.plain)
                .onHover { hovered = $0 }
                .help("Open \(chip.citation.value) in Notes")
                .accessibilityLabel(Text("Open \(chip.name) in Notes"))
                .accessibilityValue(Text(verbatim: chip.citation.value))
            } else {
                label
                    .help(chip.citation.value)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(verbatim: chip.name))
                    .accessibilityValue(Text(verbatim: chip.citation.value))
            }
        }
    }

    private var label: some View {
        HStack(spacing: Space.s1) {
            Image(systemName: "doc.text")
                .iconRole(.caption)
                .foregroundStyle(hovered ? Theme.accentText : Theme.inkMuted)
                .accessibilityHidden(true)
            Text(verbatim: chip.name)
                .textRole(.caption, lineBox: false)
                .foregroundStyle(hovered ? Theme.accentText : Theme.inkBody)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(.horizontal, Space.s2)
        .padding(.vertical, Space.s1)
        .background(Capsule(style: .continuous).fill(hovered ? Theme.softFillHover : Theme.softFill))
        .contentShape(Capsule(style: .continuous))
    }
}

/// Chips left to right, wrapping to the next row. A chip wider than the row is offered the row's width (its
/// name then shortens in the middle; the whole path stays in its tooltip).
struct SourceChipFlow: Layout {
    var spacing: CGFloat = Space.s2

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        let rows = arrange(subviews, width: width)
        let used = rows.map(\.width).max() ?? 0
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(0, rows.count - 1))
        return CGSize(width: proposal.width.map { min($0, used) } ?? used, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(subviews, width: bounds.width) {
            var x = bounds.minX
            for item in row.items {
                subviews[item.index].place(
                    at: CGPoint(x: x, y: y + (row.height - item.size.height) / 2), anchor: .topLeading,
                    proposal: ProposedViewSize(item.size))
                x += item.size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row {
        var items: [(index: Int, size: CGSize)] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> [Row] {
        var rows: [Row] = []
        var current = Row()
        for index in subviews.indices {
            var size = subviews[index].sizeThatFits(.unspecified)
            if size.width > width {
                size = subviews[index].sizeThatFits(ProposedViewSize(width: width, height: nil))
            }
            let needed = current.items.isEmpty ? size.width : current.width + spacing + size.width
            if needed > width, !current.items.isEmpty {
                rows.append(current)
                current = Row()
            }
            current.width = current.items.isEmpty ? size.width : current.width + spacing + size.width
            current.height = max(current.height, size.height)
            current.items.append((index, size))
        }
        if !current.items.isEmpty { rows.append(current) }
        return rows
    }
}
