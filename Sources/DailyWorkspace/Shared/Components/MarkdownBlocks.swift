import AppKit
import Foundation
import SwiftUI

/// One block of Markdown text, parsed from lines so a block never depends on the rest of the text: front matter,
/// headings, list items (bullets, numbers and task boxes, with their nesting), quotes, paragraphs, fenced code and
/// rules. Pure, so it can be tested without a view. Shared by the Notes preview, Today's note preview and Assistant
/// answers.
///
/// Rendering only: a task box is drawn as the text writes it and is never read as a task or a status, and the
/// text of every block is kept as written (inline Markdown is drawn by `MarkdownBlocksView`).
enum MarkdownBlock: Equatable {
    enum Marker: Equatable {
        case bullet
        case number(String)
        case task(done: Bool)
    }

    case frontMatter(String)
    case heading(level: Int, text: String)
    case item(marker: Marker, text: String, depth: Int)
    /// Consecutive `>` lines, without their marks, joined by line breaks.
    case quote(String)
    case paragraph(String)
    case code(String)
    case rule

    /// The blocks of `text`. With `frontMatter`, a leading `---` … `---` block is front matter (a note); without
    /// it (an Assistant answer) a leading `---` is a rule.
    static func parse(_ text: String, frontMatter: Bool = true) -> [MarkdownBlock] {
        var parser = Parser()
        var lines = text.components(separatedBy: "\n")[...]
        if frontMatter, lines.first == "---", let end = lines.dropFirst().firstIndex(of: "---") {
            parser.blocks.append(.frontMatter(lines[lines.startIndex...end].joined(separator: "\n")))
            lines = lines[(end + 1)...]
        }
        for line in lines { parser.read(line) }
        return parser.finish()
    }

    /// Reads lines in order, holding the paragraph, quote or fenced code still open.
    private struct Parser {
        var blocks: [MarkdownBlock] = []
        private var paragraph: [String] = []
        private var quote: [String] = []
        private var code: [String]?

        mutating func read(_ line: String) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if code != nil {
                if trimmed.hasPrefix("```") {
                    closeCode()
                } else {
                    code?.append(line)
                }
                return
            }
            if trimmed.hasPrefix(">") {
                flushParagraph()
                quote.append(Self.unquoted(trimmed))
                return
            }
            flushQuote()
            if trimmed.hasPrefix("```") {
                flushParagraph()
                code = []
            } else if trimmed.isEmpty {
                flushParagraph()
            } else if let block = MarkdownBlock.block(for: line, trimmed: trimmed) {
                flushParagraph()
                blocks.append(block)
            } else {
                paragraph.append(trimmed)
            }
        }

        /// The blocks, with an unclosed code fence kept as code.
        mutating func finish() -> [MarkdownBlock] {
            if code != nil { closeCode() }
            flushQuote()
            flushParagraph()
            return blocks
        }

        private mutating func closeCode() {
            blocks.append(.code((code ?? []).joined(separator: "\n")))
            code = nil
        }

        private mutating func flushParagraph() {
            if !paragraph.isEmpty { blocks.append(.paragraph(paragraph.joined(separator: "\n"))) }
            paragraph = []
        }

        private mutating func flushQuote() {
            if !quote.isEmpty { blocks.append(.quote(quote.joined(separator: "\n"))) }
            quote = []
        }

        /// A quote line without its `>` and the one space after it.
        private static func unquoted(_ trimmed: String) -> String {
            let rest = trimmed.dropFirst()
            return String(rest.hasPrefix(" ") ? rest.dropFirst() : rest)
        }
    }

    /// A heading, list item or rule on one line, or nil for paragraph text.
    private static func block(for line: String, trimmed: String) -> MarkdownBlock? {
        if ["---", "***", "___"].contains(trimmed) { return .rule }
        if let hashes = trimmed.firstIndex(where: { $0 != "#" }), trimmed[hashes] == " ",
            case let level = trimmed.distance(from: trimmed.startIndex, to: hashes), (1...6).contains(level)
        {
            return .heading(level: level, text: String(trimmed[hashes...]).trimmingCharacters(in: .whitespaces))
        }
        let depth = line.prefix { $0 == " " || $0 == "\t" }.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) } / 2
        for bullet in ["- ", "* ", "+ "] where trimmed.hasPrefix(bullet) {
            let rest = trimmed.dropFirst(2)
            for (box, done) in [("[ ] ", false), ("[x] ", true), ("[X] ", true)] where rest.hasPrefix(box) {
                return .item(marker: .task(done: done), text: String(rest.dropFirst(4)), depth: depth)
            }
            return .item(marker: .bullet, text: String(rest), depth: depth)
        }
        if let dot = trimmed.firstIndex(where: { !$0.isNumber }), dot > trimmed.startIndex,
            [".", ")"].contains(trimmed[dot]), trimmed[trimmed.index(after: dot)...].hasPrefix(" ")
        {
            let number = String(trimmed[...dot])
            return .item(marker: .number(number), text: String(trimmed.dropFirst(number.count + 1)), depth: depth)
        }
        return nil
    }

    /// Inline Markdown (bold, italics, code, links) with the line breaks kept; the plain text if it does not parse.
    /// With `webLinksOnly`, only http and https links with a host stay links, as Projects renders note prose
    /// (`ProjectDetailCard.renderMarkdown`): `file:`, `mailto:` and custom-scheme links read as plain text, so the
    /// text never opens an untrusted location.
    static func inline(_ text: String, webLinksOnly: Bool = false) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(
            interpretedSyntax: .inlineOnlyPreservingWhitespace, failurePolicy: .returnPartiallyParsedIfPossible)
        var rendered = (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
        guard webLinksOnly else { return rendered }
        let untrusted = rendered.runs.compactMap { run -> Range<AttributedString.Index>? in
            guard let url = run.link else { return nil }
            let web = ["http", "https"].contains(url.scheme?.lowercased() ?? "") && url.host?.isEmpty == false
            return web ? nil : run.range
        }
        for range in untrusted { rendered[range].link = nil }
        return rendered
    }
}

/// Markdown drawn as blocks at a base text size: headings in weight with the header trait, list items with their
/// marker and nesting, task boxes as static glyphs (never a status), quotes in the muted ink after a separator
/// rule, fenced code in monospace on the quiet fill, and rules. Inline Markdown (bold, italics, code, links) is kept
/// inside each block; with `webLinksOnly`, only web links stay clickable. Read-only and selectable; it never edits or
/// reinterprets the text.
struct MarkdownBlocksView: View {
    /// How much larger headings are than the body.
    enum Headings {
        /// A note: 1.6×, 1.33×, 1.2× and 1.07× the body (the editor's sizes); levels 5 and 6 at body size.
        case document
        /// A conversation: 1.3×, 1.15×, then body size, all in weight.
        case compact

        var scale: [CGFloat] {
            switch self {
            case .document: return [1.6, 1.33, 1.2, 1.07]
            case .compact: return [1.3, 1.15]
            }
        }
    }

    /// The faces blocks are drawn in.
    enum Typeface {
        /// The system font (Assistant answers, Notes' preview).
        case system
        /// The Playground faces: Bricolage Grotesque headings over DM Sans text, for a reading view.
        case playground
    }

    let blocks: [MarkdownBlock]
    var baseSize: CGFloat
    var headings: Headings
    var typeface: Typeface
    /// Extra room between the lines of one block.
    var lineSpacing: CGFloat
    /// Only http and https links stay clickable (`MarkdownBlock.inline(_:webLinksOnly:)`).
    var webLinksOnly: Bool

    init(
        _ text: String, baseSize: CGFloat = TextRole.body.size, headings: Headings = .compact,
        frontMatter: Bool = false, lineSpacing: CGFloat = 2, webLinksOnly: Bool = false, typeface: Typeface = .system
    ) {
        self.blocks = MarkdownBlock.parse(text, frontMatter: frontMatter)
        self.baseSize = baseSize
        self.headings = headings
        self.typeface = typeface
        self.lineSpacing = lineSpacing
        self.webLinksOnly = webLinksOnly
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s2) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { index, block in
                MarkdownBlockView(block: block, style: style, first: index == 0)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .textSelection(.enabled)
    }

    private var style: MarkdownBlockStyle {
        MarkdownBlockStyle(
            baseSize: baseSize, headingScale: headings.scale, lineSpacing: lineSpacing, webLinksOnly: webLinksOnly,
            typeface: typeface)
    }
}

/// The sizes one `MarkdownBlocksView` draws its blocks at.
private struct MarkdownBlockStyle {
    let baseSize: CGFloat
    let headingScale: [CGFloat]
    let lineSpacing: CGFloat
    let webLinksOnly: Bool
    let typeface: MarkdownBlocksView.Typeface

    /// Body text at `size`, in the system face or DM Sans.
    func text(size: CGFloat, weight: NSFont.Weight = .regular) -> Font {
        face(.text, size: size, weight: weight)
    }

    /// A heading: the system face, or Bricolage Grotesque in the Playground reading view.
    func heading(level: Int) -> Font {
        face(.display, size: headingSize(level), weight: level <= 2 ? .bold : .semibold)
    }

    private func face(_ family: TextRole.Family, size: CGFloat, weight: NSFont.Weight) -> Font {
        if typeface == .playground, let font = PlaygroundFonts.font(family, size: size, weight: weight) {
            return Font(font as CTFont)
        }
        switch weight {
        case .bold: return .system(size: size, weight: .bold)
        case .semibold: return .system(size: size, weight: .semibold)
        default: return .system(size: size)
        }
    }

    func headingSize(_ level: Int) -> CGFloat {
        let index = min(max(level, 1), 6) - 1
        return (baseSize * (index < headingScale.count ? headingScale[index] : 1)).rounded()
    }

    /// Code and front matter: a step under the body, as the editor draws them.
    var codeSize: CGFloat { baseSize >= 15 ? baseSize - 2 : baseSize - 1 }
}

private struct MarkdownBlockView: View {
    let block: MarkdownBlock
    let style: MarkdownBlockStyle
    /// The first block takes no extra room above a heading.
    let first: Bool

    var body: some View {
        switch block {
        case .frontMatter(let text):
            Text(verbatim: text)
                .font(.system(size: style.codeSize, design: .monospaced))
                .foregroundStyle(Theme.inkMuted)
                .fixedSize(horizontal: false, vertical: true)
        case .heading(let level, let text):
            inline(text, font: style.heading(level: level))
                .foregroundStyle(Theme.ink)
                .padding(.top, first ? 0 : level <= 2 ? Space.s2 : Space.s1)
                .accessibilityAddTraits(.isHeader)
        case .item(let marker, let text, let depth):
            HStack(alignment: .firstTextBaseline, spacing: Space.s1Half) {
                mark(marker)
                inline(text).foregroundStyle(Theme.inkBody)
            }
            .padding(.leading, CGFloat(depth) * Space.s4)
            .accessibilityElement(children: .combine)
        case .quote(let text):
            inline(text)
                .foregroundStyle(Theme.inkMuted)
                .padding(.leading, Space.s3)
                .overlay(alignment: .leading) {
                    Rectangle().fill(Theme.separator).frame(width: Metrics.markStroke).accessibilityHidden(true)
                }
        case .paragraph(let text):
            inline(text).foregroundStyle(Theme.inkBody)
        case .code(let text):
            Text(verbatim: text)
                .font(.system(size: style.codeSize, design: .monospaced))
                .foregroundStyle(Theme.ink)
                .lineSpacing(style.lineSpacing)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, Space.s2)
                .padding(.vertical, Space.s1Half)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.fill, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
        case .rule:
            Divider().padding(.vertical, Space.s1)
        }
    }

    private func inline(_ text: String, font: Font? = nil) -> some View {
        Text(MarkdownBlock.inline(text, webLinksOnly: style.webLinksOnly))
            .font(font ?? style.text(size: style.baseSize))
            .lineSpacing(style.lineSpacing)
            .tint(Theme.accentText)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// A list item's marker in the muted ink: a bullet, its number, or a static box glyph.
    @ViewBuilder private func mark(_ marker: MarkdownBlock.Marker) -> some View {
        switch marker {
        case .bullet:
            Text(verbatim: "•").font(.system(size: style.baseSize)).foregroundStyle(Theme.inkMuted)
        case .number(let number):
            Text(verbatim: number)
                .font(.system(size: style.baseSize))
                .monospacedDigit()
                .foregroundStyle(Theme.inkMuted)
        case .task(let done):
            Image(systemName: done ? "checkmark.square" : "square")
                .font(.system(size: style.baseSize))
                .foregroundStyle(Theme.inkMuted)
                .accessibilityLabel(done ? "Checked box" : "Empty box")
        }
    }
}
