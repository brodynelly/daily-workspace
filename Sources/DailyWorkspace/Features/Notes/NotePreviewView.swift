import Foundation
import SwiftUI

/// A live Markdown preview beside the editor, at the editor's text size and in a readable column, on the muted
/// surface so it reads as the rendered copy, not a second editor. It only draws the note's text; it never edits it.
struct NotePreviewView: View {
    let text: String

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Space.s2) {
                ForEach(Array(PreviewBlock.parse(text).enumerated()), id: \.offset) { _, block in
                    PreviewBlockView(block: block)
                }
            }
            .textSelection(.enabled)
            .frame(maxWidth: ReadableColumn.lineWidth, alignment: .leading)
            .padding(.horizontal, ReadableColumn.minimumInset)
            .padding(.vertical, ReadableColumn.verticalInset)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.surfaceMuted)
        .accessibilityLabel("Markdown preview")
    }
}

/// One block of a note for the preview. Parsed from lines, so a block never depends on the rest of the note.
enum PreviewBlock: Equatable {
    enum Marker: Equatable {
        case bullet
        case number(String)
        case task(done: Bool)
    }

    case frontMatter(String)
    case heading(level: Int, text: String)
    case item(marker: Marker, text: String, depth: Int)
    case paragraph(String)
    case code(String)
    case rule

    static func parse(_ text: String) -> [PreviewBlock] {
        var blocks: [PreviewBlock] = []
        var lines = text.components(separatedBy: "\n")[...]
        if lines.first == "---", let end = lines.dropFirst().firstIndex(of: "---") {
            blocks.append(.frontMatter(lines[lines.startIndex...end].joined(separator: "\n")))
            lines = lines[(end + 1)...]
        }
        var paragraph: [String] = []
        var code: [String]?
        func flush() {
            if !paragraph.isEmpty { blocks.append(.paragraph(paragraph.joined(separator: "\n"))) }
            paragraph = []
        }
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if var open = code {
                if trimmed.hasPrefix("```") {
                    blocks.append(.code(open.joined(separator: "\n")))
                    code = nil
                } else {
                    open.append(line)
                    code = open
                }
                continue
            }
            if trimmed.hasPrefix("```") {
                flush()
                code = []
            } else if trimmed.isEmpty {
                flush()
            } else if let block = block(for: line, trimmed: trimmed) {
                flush()
                blocks.append(block)
            } else {
                paragraph.append(trimmed)
            }
        }
        if let code { blocks.append(.code(code.joined(separator: "\n"))) }
        flush()
        return blocks
    }

    /// A heading, list item or rule on one line, or nil for paragraph text.
    private static func block(for line: String, trimmed: String) -> PreviewBlock? {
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
}

/// Draws one preview block in the editor's type: headings scaled from the body size, list marks in the accent
/// text, front matter and code in monospace.
private struct PreviewBlockView: View {
    let block: PreviewBlock

    var body: some View {
        switch block {
        case .frontMatter(let text):
            Text(verbatim: text)
                .font(.system(size: MarkdownStyler.baseSize - 2, design: .monospaced))
                .foregroundStyle(Theme.inkMuted)
        case .heading(let level, let text):
            inline(text, font: .system(size: MarkdownStyler.headingSize(level: level), weight: .bold))
                .foregroundStyle(Theme.ink)
                .padding(.top, level <= 2 ? Space.s3 : Space.s2)
                .accessibilityAddTraits(.isHeader)
        case .item(let marker, let text, let depth):
            HStack(alignment: .firstTextBaseline, spacing: Space.s2) {
                mark(marker)
                inline(text)
                    .foregroundStyle(isDone(marker) ? Theme.inkMuted : Theme.inkBody)
                    .strikethrough(isDone(marker))
            }
            .padding(.leading, CGFloat(depth) * Space.s4)
        case .paragraph(let text):
            inline(text).foregroundStyle(Theme.inkBody)
        case .code(let text):
            Text(verbatim: text)
                .font(.system(size: MarkdownStyler.baseSize - 2, design: .monospaced))
                .foregroundStyle(Theme.ink)
                .padding(Space.s2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.fill, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
        case .rule:
            Divider().padding(.vertical, Space.s2)
        }
    }

    private func inline(_ text: String, font: Font = .system(size: MarkdownStyler.baseSize)) -> Text {
        let attributed =
            (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(text)
        return Text(attributed).font(font)
    }

    @ViewBuilder private func mark(_ marker: PreviewBlock.Marker) -> some View {
        switch marker {
        case .bullet:
            Text(verbatim: "•").foregroundStyle(Theme.accentText)
        case .number(let number):
            Text(verbatim: number).monospacedDigit().foregroundStyle(Theme.accentText)
        case .task(let done):
            Image(systemName: done ? "checkmark.square" : "square")
                .foregroundStyle(Theme.accentText)
                .accessibilityLabel(done ? "Checked" : "Unchecked")
        }
    }

    private func isDone(_ marker: PreviewBlock.Marker) -> Bool { marker == .task(done: true) }
}
