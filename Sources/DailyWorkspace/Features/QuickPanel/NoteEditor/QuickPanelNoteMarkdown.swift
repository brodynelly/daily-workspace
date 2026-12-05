import Foundation

/// Where the note popup styles Markdown: kinds and UTF-16 ranges over the exact text. It only reads; the styler
/// turns spans into attributes and never edits a character.
enum QuickPanelNoteMarkdown {
    enum Kind: Equatable {
        /// A heading line, `#` marks included.
        case heading(Int)
        /// Syntax drawn dimmed: `#`, `**`, `` ` ``, `[`, `](`, `)`, `>`.
        case marker
        case bold, italic, strike
        /// Inline code between its backticks.
        case code
        /// A fenced block from its opening fence line through its closing one.
        case codeBlock
        /// A ```` ``` ```` or `~~~` fence line.
        case fence
        /// YAML front matter at the very top, between `---` lines.
        case frontMatter
        /// A link's visible label (or a wikilink's target).
        case link
        /// A link's URL.
        case url
        /// A list bullet or number.
        case bullet
        /// A `[ ]` / `[x]` box.
        case checkbox(checked: Bool)
        /// The text of a checked item.
        case done
        /// A quote line.
        case quote
        /// A `---` / `***` / `___` rule.
        case divider
    }

    struct Span: Equatable {
        let kind: Kind
        let range: NSRange
    }

    private static let heading = QuickPanelNotePattern.make(#"^[ \t]{0,3}(#{1,6})(?:[ \t]+.*)?$"#)
    private static let divider = QuickPanelNotePattern.make(#"^ {0,3}([-*_])(?:[ \t]*\1){2,}[ \t]*$"#)
    private static let quote = QuickPanelNotePattern.make(#"^[ \t]*(>)[ \t]?.*$"#)
    private static let list = QuickPanelNotePattern.make(
        #"^[ \t]*(?:>[ \t]?)?[ \t]*([-*+]|[0-9]{1,9}[.)])[ \t]+(?:(\[([ xX])\])(?=[ \t]|$)[ \t]*(.*))?"#)
    private static let code = QuickPanelNotePattern.make(#"(`+)([^`\r\n]+?)\1(?!`)"#)
    private static let link = QuickPanelNotePattern.make(#"(!?\[)([^\]\r\n]*)(\]\()([^)\r\n]*)(\))"#)
    private static let wikilink = QuickPanelNotePattern.make(#"(!?\[\[)([^\]\r\n]+)(\]\])"#)
    private static let bold = QuickPanelNotePattern.make(#"(\*\*|__)(?=\S)(.+?)(?<=\S)\1"#)
    private static let italicStar = QuickPanelNotePattern.make(
        #"(?<![*\w])(\*)(?=[^\s*])(.+?)(?<=[^\s*])(\*)(?![*\w])"#)
    private static let italicUnderscore = QuickPanelNotePattern.make(
        #"(?<![_\w])(_)(?=[^\s_])(.+?)(?<=[^\s_])(_)(?![_\w])"#)
    private static let strike = QuickPanelNotePattern.make(#"(~~)(?=\S)(.+?)(?<=\S)(~~)"#)

    static func spans(in text: String) -> [Span] {
        let source = text as NSString
        let full = NSRange(location: 0, length: source.length)
        var spans: [Span] = []
        // Fenced code and front matter take their lines whole: no Markdown is styled inside them.
        let literal = literalBlocks(in: source, into: &spans)
        func outsideLiteral(_ range: NSRange) -> Bool {
            !literal.contains { NSIntersectionRange($0, range).length > 0 || $0.contains(range.location) }
        }
        func each(_ pattern: NSRegularExpression, _ body: (NSTextCheckingResult) -> Void) {
            pattern.enumerateMatches(in: text, range: full) { match, _, _ in
                if let match, outsideLiteral(match.range) { body(match) }
            }
        }

        each(heading) { match in
            spans.append(Span(kind: .heading(match.range(at: 1).length), range: match.range))
            spans.append(Span(kind: .marker, range: match.range(at: 1)))
        }
        each(divider) { spans.append(Span(kind: .divider, range: $0.range)) }
        each(quote) { match in
            spans.append(Span(kind: .quote, range: match.range))
            spans.append(Span(kind: .marker, range: match.range(at: 1)))
        }
        each(list) { match in
            spans.append(Span(kind: .bullet, range: match.range(at: 1)))
            let box = match.range(at: 2)
            guard box.location != NSNotFound else { return }
            let checked = source.substring(with: match.range(at: 3)) != " "
            spans.append(Span(kind: .checkbox(checked: checked), range: box))
            if checked, match.range(at: 4).length > 0 { spans.append(Span(kind: .done, range: match.range(at: 4))) }
        }

        // Inline code hides everything inside it; a link's URL hides emphasis marks in it.
        var inline: [NSRange] = []
        each(code) { match in
            inline.append(match.range)
            spans.append(Span(kind: .marker, range: match.range(at: 1)))
            spans.append(Span(kind: .code, range: match.range(at: 2)))
            let closing = NSRange(location: NSMaxRange(match.range(at: 2)), length: match.range(at: 1).length)
            spans.append(Span(kind: .marker, range: closing))
        }
        func outsideCode(_ range: NSRange) -> Bool { !inline.contains { NSIntersectionRange($0, range).length > 0 } }
        each(link) { match in
            guard outsideCode(match.range) else { return }
            inline.append(match.range(at: 4))
            spans.append(contentsOf: [1, 3, 5].map { Span(kind: .marker, range: match.range(at: $0)) })
            spans.append(Span(kind: .link, range: match.range(at: 2)))
            spans.append(Span(kind: .url, range: match.range(at: 4)))
        }
        each(wikilink) { match in
            guard outsideCode(match.range) else { return }
            spans.append(Span(kind: .marker, range: match.range(at: 1)))
            spans.append(Span(kind: .link, range: match.range(at: 2)))
            spans.append(Span(kind: .marker, range: match.range(at: 3)))
        }
        for (pattern, kind) in [
            (bold, Kind.bold), (italicStar, .italic), (italicUnderscore, .italic), (strike, .strike),
        ] {
            each(pattern) { match in
                guard outsideCode(match.range) else { return }
                let delimiter = match.range(at: 1).length
                spans.append(Span(kind: kind, range: match.range(at: 2)))
                spans.append(Span(kind: .marker, range: NSRange(location: match.range.location, length: delimiter)))
                spans.append(
                    Span(
                        kind: .marker, range: NSRange(location: NSMaxRange(match.range) - delimiter, length: delimiter))
                )
            }
        }
        return spans
    }

    /// Adds fence, code-block and front-matter spans and returns their ranges (terminators included), which the
    /// other patterns skip. An unclosed fence runs to the end of the note, as Obsidian draws it.
    private static func literalBlocks(in source: NSString, into spans: inout [Span]) -> [NSRange] {
        var blocks: [NSRange] = []
        var location = 0
        if let end = frontMatterEnd(in: source) {
            spans.append(Span(kind: .frontMatter, range: NSRange(location: 0, length: end.contentsEnd)))
            blocks.append(NSRange(location: 0, length: end.end))
            location = end.end
        }
        var open: QuickPanelNoteLine?
        while location < source.length {
            let line = QuickPanelNoteLine.at(location, in: source)
            if isFence(source.substring(with: line.contents)) {
                spans.append(Span(kind: .fence, range: line.contents))
                if let start = open {
                    let block = NSRange(location: start.start, length: line.contentsEnd - start.start)
                    spans.append(Span(kind: .codeBlock, range: block))
                    blocks.append(NSRange(location: start.start, length: line.end - start.start))
                    open = nil
                } else {
                    open = line
                }
            }
            guard line.end > location else { break }
            location = line.end
        }
        if let start = open {
            let block = NSRange(location: start.start, length: source.length - start.start)
            spans.append(Span(kind: .codeBlock, range: block))
            blocks.append(block)
        }
        return blocks
    }

    private static func isFence(_ line: String) -> Bool {
        let trimmed = line.drop { $0 == " " }
        return line.count - trimmed.count <= 3 && (trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~"))
    }

    /// Whether `line` (without its terminator) could open or close fenced code or front matter, so an edit that
    /// makes or changes it can move where literal blocks run.
    static func mayDelimitBlock(_ line: String) -> Bool {
        isFence(line) || line == "---" || line == "..." || line == "\u{FEFF}---"
    }

    /// The closing line of front matter that opens the note (`---` as the first line, a byte-order mark allowed).
    private static func frontMatterEnd(in source: NSString) -> QuickPanelNoteLine? {
        let first = QuickPanelNoteLine.at(0, in: source)
        let opening = source.substring(with: first.contents)
        guard opening == "---" || opening == "\u{FEFF}---", first.end > first.contentsEnd else { return nil }
        var location = first.end
        while location < source.length {
            let line = QuickPanelNoteLine.at(location, in: source)
            let text = source.substring(with: line.contents)
            if text == "---" || text == "..." { return line }
            guard line.end > location else { break }
            location = line.end
        }
        return nil
    }
}
