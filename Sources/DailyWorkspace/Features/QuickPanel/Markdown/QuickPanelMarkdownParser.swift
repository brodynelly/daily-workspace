import Foundation

/// The block parser behind `QuickPanelMarkdownDocument.parse`: one pass over the source lines. Quotes and callouts
/// parse their inner lines with a nested parser, at most `maxDepth` deep (deeper `>` lines stay text). Indented
/// lines that start no list are text, not code: in notes, indentation means nesting.
struct QuickPanelMarkdownParser {
    typealias Document = QuickPanelMarkdownDocument
    typealias Block = Document.Block
    typealias Kind = Document.Kind

    /// A fenced code block's opening line.
    struct Fence: Equatable {
        let mark: Character
        let count: Int
        let language: String
    }

    /// A table's header row and the alignments its delimiter row sets.
    struct TableHead: Equatable {
        let header: [String]
        let alignments: [Document.Alignment]
    }

    /// The list item being read; it becomes a block once nothing more can continue it.
    struct OpenItem {
        let line: Int
        let marker: Document.ListMarker
        let depth: Int
        var text: String
    }

    static let maxDepth = 6
    /// Front matter must close within this many lines, or it is read as ordinary Markdown.
    static let frontMatterLimit = 200

    private let lines: [String]
    /// The source line of `lines[0]`, so nested blocks report lines of the whole note.
    private let offset: Int
    private let depth: Int
    private var index = 0
    private var blocks: [Block] = []
    /// The open paragraph: the local index of its first line, and its lines.
    private var paragraph: (start: Int, lines: [String])?
    /// Marker columns of the open list items, outermost first.
    private var listIndents: [Int] = []
    /// The last list item, while lines may still continue it.
    private var openItem: OpenItem?
    /// Whether the open item ended on the line just before, so an unindented line continues it.
    private var itemIsAdjacent = false

    init(lines: [String], offset: Int, depth: Int) {
        self.lines = lines
        self.offset = offset
        self.depth = depth
    }

    mutating func parse(frontMatter: Bool) -> [Block] {
        if frontMatter { readFrontMatter() }
        while index < lines.count { step() }
        flushParagraph()
        flushItem()
        return blocks
    }

    private mutating func step() {
        let (indent, rest) = Self.indentation(lines[index])
        let line = Self.trimmingTrailing(rest)
        if line.isEmpty {
            flushParagraph()
            itemIsAdjacent = false
            index += 1
        } else if !readStructure(line, indent: indent) {
            readText(line, indent: indent)
        }
    }

    /// Code, headings, rules, quotes, tables and list items. Returns false when `line` starts none of them.
    private mutating func readStructure(_ line: String, indent: Int) -> Bool {
        if indent < 4 || openItem != nil, let fence = Self.fence(line) {
            flushParagraph()
            readCode(fence, indent: indent)
            return true
        }
        if indent < 4, readLeaf(line) { return true }
        if line.hasPrefix(">"), depth < Self.maxDepth {
            flushParagraph()
            readQuote()
            return true
        }
        if let head = tableHead(line) {
            flushParagraph()
            readTable(head)
            return true
        }
        if let item = Self.listItem(line) {
            flushParagraph()
            appendItem(item, indent: indent)
            return true
        }
        return false
    }

    /// A heading (ATX, or setext under an open paragraph) or a rule.
    private mutating func readLeaf(_ line: String) -> Bool {
        if let heading = Self.heading(line) {
            flushParagraph()
            append(heading, from: index)
        } else if let open = paragraph, let level = Self.setextLevel(line) {
            paragraph = nil
            append(.heading(level: level, text: .init(open.lines.joined(separator: "\n"))), from: open.start)
        } else if Self.isRule(line) {
            flushParagraph()
            append(.rule, from: index)
        } else {
            return false
        }
        index += 1
        return true
    }

    /// A list item's continuation, an embed on its own line, or paragraph text.
    private mutating func readText(_ line: String, indent: Int) {
        if continuesItem(indent: indent) {
            appendToItem(line)
            return
        }
        if paragraph == nil, let name = Self.embed(line) {
            append(.embed(name), from: index)
        } else {
            if paragraph == nil { paragraph = (index, []) }
            paragraph?.lines.append(line)
        }
        index += 1
    }

    private mutating func readFrontMatter() {
        guard let first = lines.first, Self.trimmed(first) == "---" else { return }
        let candidates = lines.indices.dropFirst().prefix(Self.frontMatterLimit)
        guard let end = candidates.first(where: { ["---", "..."].contains(Self.trimmed(lines[$0])) }) else { return }
        let properties = Self.properties(lines[1..<end])
        if !properties.isEmpty { blocks.append(Block(line: offset, kind: .properties(properties))) }
        index = end + 1
    }

    /// The fence's lines up to its closing fence, or to the end when it never closes.
    private mutating func readCode(_ fence: Fence, indent: Int) {
        let start = index
        var body: [String] = []
        index += 1
        while index < lines.count {
            let line = lines[index]
            index += 1
            if Self.closes(Self.trimmed(line), fence) { break }
            body.append(Self.dropIndent(line, columns: indent))
        }
        append(.code(language: fence.language, text: body.joined(separator: "\n")), from: start, keepsList: indent > 0)
    }

    private mutating func readQuote() {
        let start = index
        var inner: [String] = []
        while index < lines.count {
            let rest = Self.indentation(lines[index]).rest
            guard rest.hasPrefix(">") else { break }
            var body = rest.dropFirst()
            if body.first == " " || body.first == "\t" { body = body.dropFirst() }
            inner.append(String(body))
            index += 1
        }
        if let header = inner.first.flatMap(Self.calloutHeader) {
            var parser = Self(lines: Array(inner.dropFirst()), offset: offset + start + 1, depth: depth + 1)
            let blocks = parser.parse(frontMatter: false)
            append(.callout(.init(type: header.type, title: .init(header.title), blocks: blocks)), from: start)
        } else {
            var parser = Self(lines: inner, offset: offset + start, depth: depth + 1)
            append(.quote(parser.parse(frontMatter: false)), from: start)
        }
    }

    /// The header row when `line` has a pipe and the next line is a delimiter row with as many cells.
    private func tableHead(_ line: String) -> TableHead? {
        guard line.contains("|"), index + 1 < lines.count else { return nil }
        let header = Self.cells(line)
        guard let alignments = Self.alignments(Self.trimmed(lines[index + 1])), alignments.count == header.count
        else { return nil }
        return TableHead(header: header, alignments: alignments)
    }

    /// The table's rows, up to `Table.maxRows` of them and `Table.maxColumns` cells wide. Rows past the cap are
    /// still part of the table (counted, not split into cells), so they do not turn into text.
    private mutating func readTable(_ head: TableHead) {
        let start = index
        let width = min(head.header.count, Document.Table.maxColumns)
        var rows: [[QuickPanelMarkdownText]] = []
        var hiddenRows = 0
        index += 2
        while index < lines.count, lines[index].contains("|") {
            if rows.count < Document.Table.maxRows {
                rows.append(
                    Self.fit(Self.cells(Self.trimmed(lines[index])), to: width).map { QuickPanelMarkdownText($0) })
            } else {
                hiddenRows += 1
            }
            index += 1
        }
        let table = Document.Table(
            header: head.header.prefix(width).map { QuickPanelMarkdownText($0) },
            alignments: Array(head.alignments.prefix(width)), rows: rows,
            hiddenColumns: head.header.count - width, hiddenRows: hiddenRows)
        append(.table(table), from: start)
    }

    private mutating func appendItem(_ item: (marker: Document.ListMarker, text: String), indent: Int) {
        flushItem()
        while let last = listIndents.last, last >= indent { listIndents.removeLast() }
        let depth = min(listIndents.count, 8)
        listIndents.append(indent)
        openItem = OpenItem(line: offset + index, marker: item.marker, depth: depth, text: item.text)
        itemIsAdjacent = true
        index += 1
    }

    /// Right after an item any text line continues it (a lazy continuation); after a blank line, only an indented
    /// one does.
    private func continuesItem(indent: Int) -> Bool {
        guard openItem != nil, paragraph == nil else { return false }
        return itemIsAdjacent || indent > (listIndents.last ?? 0)
    }

    private mutating func appendToItem(_ line: String) {
        openItem?.text += (itemIsAdjacent ? "\n" : "\n\n") + line
        itemIsAdjacent = true
        index += 1
    }

    private mutating func flushItem() {
        guard let item = openItem else { return }
        openItem = nil
        blocks.append(
            Block(line: item.line, kind: .item(marker: item.marker, text: .init(item.text), depth: item.depth)))
    }

    private mutating func flushParagraph() {
        guard let open = paragraph else { return }
        paragraph = nil
        append(.paragraph(.init(open.lines.joined(separator: "\n"))), from: open.start)
    }

    /// Appends a block that starts on local line `start`. Anything but a list item ends the open item, and,
    /// unless it sits inside the list (`keepsList`, an indented fence), the list.
    private mutating func append(_ kind: Kind, from start: Int, keepsList: Bool = false) {
        flushItem()
        blocks.append(Block(line: offset + start, kind: kind))
        itemIsAdjacent = false
        if !keepsList { listIndents = [] }
    }
}
