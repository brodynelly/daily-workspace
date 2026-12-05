import SwiftUI

/// An Obsidian callout: its symbol and title in the type's tint over the type's soft ground, then its blocks.
struct QuickPanelMarkdownCalloutView: View {
    let callout: QuickPanelMarkdownDocument.Callout
    /// The callout's source line, which its title is on.
    let line: Int

    var body: some View {
        let tone = QuickPanelMarkdownCalloutTone(type: callout.type)
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(Image(systemName: tone.symbol))
                    .accessibilityHidden(true)
                QuickPanelMarkdownBlockView.inline(callout.title)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .panelText(.headline)
            .foregroundStyle(tone.tint)
            .accessibilityAddTraits(.isHeader)
            if !callout.blocks.isEmpty {
                QuickPanelMarkdownBlockStack(blocks: callout.blocks, skipping: line)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(QuickPanelMarkdownBlockView.box.fill(tone.ground))
        .overlay(QuickPanelMarkdownBlockView.box.strokeBorder(tone.tint.opacity(0.25), lineWidth: 0.5))
    }
}

/// A callout type's tint, ground and symbol, as Obsidian groups them. Unknown types look like `note`.
struct QuickPanelMarkdownCalloutTone {
    let tint: Color
    let ground: Color
    let symbol: String

    private static let symbols: [String: String] = [
        "note": "pencil", "abstract": "doc.text", "summary": "doc.text", "tldr": "doc.text", "info": "info.circle",
        "todo": "checkmark.circle", "tip": "flame", "hint": "flame", "important": "flame", "success": "checkmark",
        "check": "checkmark", "done": "checkmark", "question": "questionmark.circle", "help": "questionmark.circle",
        "faq": "questionmark.circle", "warning": "exclamationmark.triangle", "caution": "exclamationmark.triangle",
        "attention": "exclamationmark.triangle", "failure": "xmark", "fail": "xmark", "missing": "xmark",
        "danger": "bolt", "error": "bolt", "bug": "ladybug", "example": "list.bullet", "quote": "quote.opening",
        "cite": "quote.opening",
    ]
    private static let warm: Set<String> = ["question", "help", "faq", "warning", "caution", "attention"]
    private static let alarm: Set<String> = ["failure", "fail", "missing", "danger", "error", "bug"]
    private static let neutral: Set<String> = ["example", "quote", "cite"]

    init(type: String) {
        let type = type.lowercased()
        symbol = Self.symbols[type] ?? "pencil"
        if Self.warm.contains(type) {
            (tint, ground) = (PascalInk.gold, PascalInk.goldSoft)
        } else if Self.alarm.contains(type) {
            (tint, ground) = (PascalInk.coral, PascalInk.coralSoft)
        } else if Self.neutral.contains(type) {
            (tint, ground) = (PascalInk.secondary, PascalInk.pane)
        } else {
            (tint, ground) = (PascalInk.cyan, PascalInk.cyanSoft)
        }
    }
}

/// A GitHub pipe table as a grid: the header row on the `header` ground, hairlines between rows, each column in
/// its delimiter row's alignment. Cells wrap. Row `r` takes the id of its source line, `line + 2 + r`, so a
/// keyboard scroll lands on it; columns and rows past the caps are named in a "Truncated" note under the grid.
struct QuickPanelMarkdownTableView: View {
    let table: QuickPanelMarkdownDocument.Table
    /// The header row's source line.
    let line: Int
    private typealias Ink = PascalInk

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            grid
            if let note = Self.truncationNote(table) {
                Text(note)
                    .panelText(.caption)
                    .foregroundStyle(Ink.tertiary)
            }
        }
    }

    private var grid: some View {
        Grid(alignment: .topLeading, horizontalSpacing: 0, verticalSpacing: 0) {
            GridRow {
                ForEach(table.header.indices, id: \.self) { column in
                    cell(table.header[column], column: column, header: true)
                }
            }
            ForEach(table.rows.indices, id: \.self) { row in
                Rectangle()
                    .fill(Ink.subtleRule)
                    .frame(height: 0.5)
                    .gridCellUnsizedAxes(.horizontal)
                GridRow {
                    ForEach(table.header.indices, id: \.self) { column in
                        if column == 0 {
                            cell(table.rows[row][column], column: column, header: false).id(line + 2 + row)
                        } else {
                            cell(table.rows[row][column], column: column, header: false)
                        }
                    }
                }
            }
        }
        .background(QuickPanelMarkdownBlockView.box.fill(Ink.pane))
        .clipShape(QuickPanelMarkdownBlockView.box)
        .overlay(QuickPanelMarkdownBlockView.box.strokeBorder(Ink.subtleRule, lineWidth: 0.5))
    }

    /// What the caps left out, or nil when the whole table is shown.
    static func truncationNote(_ table: QuickPanelMarkdownDocument.Table) -> String? {
        let parts = [(table.hiddenRows, "row"), (table.hiddenColumns, "column")].compactMap { count, noun in
            count > 0 ? "\(count.formatted()) more \(noun)\(count == 1 ? "" : "s")" : nil
        }
        guard !parts.isEmpty else { return nil }
        return "Truncated: \(parts.joined(separator: " and ")) not shown."
    }

    private func cell(_ text: QuickPanelMarkdownText, column: Int, header: Bool) -> some View {
        let alignment = table.alignments[column]
        return QuickPanelMarkdownBlockView.inline(text)
            .panelText(.subtitle, weight: header ? .semibold : nil)
            .foregroundStyle(header ? Ink.title : Ink.primary)
            .multilineTextAlignment(alignment == .center ? .center : alignment == .trailing ? .trailing : .leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(
                maxWidth: .infinity, maxHeight: .infinity,
                alignment: alignment == .center ? .top : alignment == .trailing ? .topTrailing : .topLeading
            )
            .background(header ? Ink.header : .clear)
    }
}

extension QuickPanelMarkdownInline {
    private typealias Ink = PascalInk

    /// The embed chip's mark, drawn as text: an inline image is never loaded.
    static let embedGlyph = "\u{29C9}"

    /// The runs as one flat attributed string, for one `Text`. Bold, italic and strike are presentation intents on
    /// the role's font; code is SF Mono (`PanelText.code`) on the `header` ground; highlights sit on the gold
    /// ground; links and wiki links are blue and underlined, so they do not rely on colour alone, and only web and
    /// mail links carry a URL. An embed inside a line is its mark and name on the `header` ground. Never build this
    /// by interpolating one `Text` into the next: thousands of runs nest that deep and overflow the stack.
    static func attributed(_ runs: [Run]) -> AttributedString {
        var result = AttributedString()
        for run in runs {
            let shown = run.kind == .embed ? "\u{2009}\(embedGlyph)\u{2009}\(run.text)\u{2009}" : run.text
            var piece = AttributedString(shown)
            var intent: InlinePresentationIntent = []
            if run.style.contains(.bold) { intent.insert(.stronglyEmphasized) }
            if run.style.contains(.italic) { intent.insert(.emphasized) }
            if run.style.contains(.strike) { intent.insert(.strikethrough) }
            if !intent.isEmpty { piece.inlinePresentationIntent = intent }
            if run.style.contains(.code) {
                piece.font = PanelText.code.font()
                piece.foregroundColor = Ink.title
                piece.backgroundColor = Ink.header
            }
            if run.style.contains(.highlight) {
                piece.foregroundColor = Ink.title
                piece.backgroundColor = Ink.goldSoft
            }
            decorate(&piece, kind: run.kind)
            result.append(piece)
        }
        return result
    }

    private static func decorate(_ piece: inout AttributedString, kind: Kind) {
        switch kind {
        case .text:
            break
        case .link(let url):
            piece.foregroundColor = Ink.cyan
            piece.underlineStyle = .single
            if let url { piece.link = url }
        case .wiki:
            piece.foregroundColor = Ink.cyan
            piece.underlineStyle = .single
        case .tag:
            piece.foregroundColor = Ink.cyan
            piece.backgroundColor = Ink.cyanSoft
        case .embed:
            piece.foregroundColor = Ink.secondary
            piece.backgroundColor = Ink.header
        }
    }
}
