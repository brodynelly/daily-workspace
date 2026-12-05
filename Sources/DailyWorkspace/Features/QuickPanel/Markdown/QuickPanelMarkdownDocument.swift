import Foundation

/// A note or file as Markdown blocks, for `QuickPanelMarkdownDocumentView` (Obsidian's reading view, read-only).
///
/// Every block keeps the 0-based source line it starts on, and `anchors` lists the source lines the view can scroll
/// to (block tops, and inside tall blocks each code line, table row and quoted block), so a keyboard scroll by source
/// line lands inside a long block too. Only Markdown syntax is removed: the words are kept exactly as read, nothing is
/// read as a task or a status, and syntax the parser does not know stays plain text. Lines are split at LF (a CRLF
/// ending counts as one break and its CR is dropped); notes longer than `lineCap` lines are cut and say so. Inline
/// Markdown is parsed once here, never in a view body.
struct QuickPanelMarkdownDocument: Equatable, Sendable {
    /// Source lines rendered before the rest is cut with a "Truncated" note.
    static let lineCap = 5_000

    struct Block: Equatable, Sendable {
        /// The 0-based source line the block starts on.
        let line: Int
        let kind: Kind
    }

    enum ListMarker: Equatable, Sendable {
        case bullet
        /// The number and its delimiter as written: `1.` or `2)`.
        case number(String)
        /// A `- [ ]` or `- [x]` box, drawn as written. It is never read as a task.
        case task(done: Bool)
    }

    /// One YAML front-matter line, shown in the properties list.
    struct Property: Equatable, Sendable {
        let key: String
        let value: String
    }

    enum Alignment: Equatable, Sendable {
        case leading, center, trailing
    }

    /// A GitHub pipe table, cut to `maxColumns` columns and `maxRows` rows. Every row has `header.count` cells.
    struct Table: Equatable, Sendable {
        static let maxColumns = 20
        static let maxRows = 200

        let header: [QuickPanelMarkdownText]
        let alignments: [Alignment]
        let rows: [[QuickPanelMarkdownText]]
        /// Columns and rows left out by the caps.
        var hiddenColumns = 0
        var hiddenRows = 0
    }

    /// An Obsidian callout (`> [!note] Title`).
    struct Callout: Equatable, Sendable {
        /// The type as written, for example `note` or `warning`.
        let type: String
        let title: QuickPanelMarkdownText
        let blocks: [Block]
    }

    enum Kind: Equatable, Sendable {
        case properties([Property])
        case heading(level: Int, text: QuickPanelMarkdownText)
        /// Its source lines joined by line breaks, as Obsidian shows them.
        case paragraph(QuickPanelMarkdownText)
        case item(marker: ListMarker, text: QuickPanelMarkdownText, depth: Int)
        /// Code lines joined by LF; the first one is the line after the fence.
        case code(language: String, text: String)
        case quote([Block])
        case callout(Callout)
        case table(Table)
        /// An image or embed that fills its line: a chip with its name. Never loaded.
        case embed(String)
        case rule
    }

    /// A source line the view marks as a scroll target, and the top-level block line that holds it.
    struct Anchor: Equatable, Sendable {
        let line: Int
        let top: Int
    }

    let blocks: [Block]
    /// Every source line, including those cut after `lineCap`.
    let lineCount: Int
    /// Source lines left out after `lineCap`; 0 when the whole text is shown.
    let truncatedLines: Int
    /// Scroll targets in source order. The view gives each of these lines an `id`, and only these.
    let anchors: [Anchor]

    init(blocks: [Block], lineCount: Int, truncatedLines: Int) {
        self.blocks = blocks
        self.lineCount = lineCount
        self.truncatedLines = truncatedLines
        var anchors: [Anchor] = []
        Self.collectAnchors(blocks, top: nil, skipping: nil, into: &anchors)
        self.anchors = anchors
    }

    static let empty = QuickPanelMarkdownDocument(blocks: [], lineCount: 0, truncatedLines: 0)

    /// Nothing to draw: no blocks and nothing cut (only a byte-order mark, blank lines or empty front matter). The
    /// view says "Empty" rather than show a blank pane.
    var isEmpty: Bool { blocks.isEmpty && truncatedLines == 0 }

    static func parse(_ text: String) -> QuickPanelMarkdownDocument {
        var lines = sourceLines(text)
        let total = lines.count
        if lines.count > lineCap { lines.removeSubrange(lineCap...) }
        // A byte-order mark is kept in the text as read, but it must not hide a first-line heading or front matter.
        if let first = lines.first, first.unicodeScalars.first == "\u{FEFF}" {
            lines[0] = String(String.UnicodeScalarView(first.unicodeScalars.dropFirst()))
        }
        var parser = QuickPanelMarkdownParser(lines: lines, offset: 0, depth: 0)
        return QuickPanelMarkdownDocument(
            blocks: parser.parse(frontMatter: true), lineCount: total, truncatedLines: total - lines.count)
    }

    /// `text` split at every LF, a CR before it dropped. Splits on scalars: `"\r\n"` is one `Character`.
    static func sourceLines(_ text: String) -> [String] {
        text.unicodeScalars.split(separator: "\n", omittingEmptySubsequences: false).map { scalars in
            var line = String.UnicodeScalarView(scalars)
            if line.last == "\r" { line.removeLast() }
            return String(line)
        }
    }

    /// The index of the block that holds source `line`: the last block that starts at or before it.
    func blockIndex(containing line: Int) -> Int {
        Self.lastIndex(in: blocks.map(\.line), atOrBefore: line) ?? 0
    }

    /// The scroll target for source `line`: the last anchor at or before it (the first one before the first
    /// anchor), or nil for a document with nothing to show.
    func anchor(containing line: Int) -> Anchor? {
        guard !anchors.isEmpty else { return nil }
        return anchors[Self.lastIndex(in: anchors.map(\.line), atOrBefore: line) ?? 0]
    }

    private static func lastIndex(in lines: [Int], atOrBefore line: Int) -> Int? {
        var low = 0
        var high = lines.count - 1
        var found: Int?
        while low <= high {
            let middle = (low + high) / 2
            if lines[middle] <= line {
                found = middle
                low = middle + 1
            } else {
                high = middle - 1
            }
        }
        return found
    }

    /// Each block's line (except a quote's first inner block, which shares its quote's line), each code line, each
    /// shown table row, and the blocks inside quotes and callouts. `QuickPanelMarkdownBlockView` sets the same ids.
    private static func collectAnchors(_ blocks: [Block], top: Int?, skipping: Int?, into anchors: inout [Anchor]) {
        for block in blocks {
            let top = top ?? block.line
            if block.line != skipping { anchors.append(Anchor(line: block.line, top: top)) }
            switch block.kind {
            case .code(_, let text):
                let count = sourceLines(text).count
                anchors += (0..<count).map { Anchor(line: block.line + 1 + $0, top: top) }
            case .table(let table):
                anchors += table.rows.indices.map { Anchor(line: block.line + 2 + $0, top: top) }
            case .quote(let inner):
                collectAnchors(inner, top: top, skipping: block.line, into: &anchors)
            case .callout(let callout):
                collectAnchors(callout.blocks, top: top, skipping: block.line, into: &anchors)
            default:
                break
            }
        }
    }
}

/// A block's text with its inline Markdown runs, parsed once with the document. Two values are equal when their
/// text is (the runs follow from it), and a string literal makes one, so tests read naturally.
struct QuickPanelMarkdownText: Equatable, Sendable, ExpressibleByStringLiteral, CustomStringConvertible {
    let text: String
    let runs: [QuickPanelMarkdownInline.Run]

    init(_ text: String) {
        self.text = text
        runs = QuickPanelMarkdownInline.parse(text)
    }

    init(stringLiteral value: String) {
        self.init(value)
    }

    var description: String { text }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.text == rhs.text
    }
}
