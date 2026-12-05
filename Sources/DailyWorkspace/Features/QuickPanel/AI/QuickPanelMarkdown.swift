import SwiftUI

/// Block-level Markdown for AI answers: headings, bullet and numbered lists, fenced code, quotes and rules,
/// with inline bold, italics, code and links. Unknown syntax falls back to plain text.
enum QuickPanelMarkdownBlock: Equatable {
    case heading(level: Int, text: String)
    case paragraph(String)
    case bullet(indent: Int, text: String)
    case numbered(indent: Int, number: String, text: String)
    case code(language: String, text: String)
    case quote(String)
    case rule

    static func parse(_ markdown: String) -> [QuickPanelMarkdownBlock] {
        var blocks: [QuickPanelMarkdownBlock] = []
        var paragraph: [String] = []
        var code: (language: String, lines: [String])?

        func flush() {
            if !paragraph.isEmpty { blocks.append(.paragraph(paragraph.joined(separator: " "))) }
            paragraph = []
        }

        for raw in markdown.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if var open = code {
                if line.hasPrefix("```") {
                    blocks.append(.code(language: open.language, text: open.lines.joined(separator: "\n")))
                    code = nil
                } else {
                    open.lines.append(raw)
                    code = open
                }
                continue
            }
            if line.hasPrefix("```") {
                flush()
                code = (String(line.dropFirst(3)).trimmingCharacters(in: .whitespaces), [])
            } else if line.isEmpty {
                flush()
            } else if let block = Self.block(line, indent: raw.prefix { $0 == " " }.count / 2) {
                flush()
                blocks.append(block)
            } else {
                paragraph.append(line)
            }
        }
        if let open = code { blocks.append(.code(language: open.language, text: open.lines.joined(separator: "\n"))) }
        flush()
        return blocks
    }

    /// A single-line block, or nil when the line continues a paragraph.
    private static func block(_ line: String, indent: Int) -> QuickPanelMarkdownBlock? {
        if let heading = heading(line) { return heading }
        if ["---", "***", "___"].contains(line) { return .rule }
        if let rest = bullet(line) { return .bullet(indent: indent, text: rest) }
        if let (number, rest) = numbered(line) { return .numbered(indent: indent, number: number, text: rest) }
        if line.hasPrefix(">") { return .quote(String(line.dropFirst()).trimmingCharacters(in: .whitespaces)) }
        return nil
    }

    private static func heading(_ line: String) -> QuickPanelMarkdownBlock? {
        let hashes = line.prefix { $0 == "#" }.count
        guard (1...6).contains(hashes), line.dropFirst(hashes).first == " " else { return nil }
        return .heading(level: hashes, text: String(line.dropFirst(hashes + 1)))
    }

    private static func bullet(_ line: String) -> String? {
        for marker in ["- ", "* ", "+ ", "• "] where line.hasPrefix(marker) {
            return String(line.dropFirst(marker.count))
        }
        return nil
    }

    private static func numbered(_ line: String) -> (String, String)? {
        let digits = line.prefix { $0.isNumber }
        guard !digits.isEmpty, digits.count <= 3 else { return nil }
        let rest = line.dropFirst(digits.count)
        guard rest.hasPrefix(". ") || rest.hasPrefix(") ") else { return nil }
        return (String(digits), String(rest.dropFirst(2)))
    }
}

/// Renders an answer in the panel's type roles: `.body` prose in the primary tier with comfortable line spacing,
/// `.title` / `.headline` headings, list text on one hanging indent, and `.code` in SF Mono on a `pane` block or a
/// `header` ground inline. `compact` tightens it to `.subtitle` for narrow places.
struct QuickPanelMarkdownView: View {
    let text: String
    var compact = false
    private typealias Ink = QuickPanelPascalSkin.Ink

    /// The list marker column: wide enough for `10.`, so list text lines up whatever the marker.
    private static let markerWidth: CGFloat = 20
    private static let indentStep: CGFloat = 18

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 6 : 10) {
            ForEach(Array(QuickPanelMarkdownBlock.parse(text).enumerated()), id: \.offset) { _, block in
                render(block)
            }
        }
        .panelText(compact ? .subtitle : .body)
        .foregroundStyle(Ink.primary)
        .lineSpacing(compact ? 2 : 3)
        .textSelection(.enabled)
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private func render(_ block: QuickPanelMarkdownBlock) -> some View {
        switch block {
        case .heading(let level, let text):
            Text(Self.inline(text))
                .panelText(level == 1 ? .title : .headline)
                .foregroundStyle(level <= 2 ? Ink.title : Ink.primary)
                .padding(.top, compact ? 2 : 6)
                .accessibilityAddTraits(.isHeader)
        case .paragraph(let text):
            Text(Self.inline(text))
        case .bullet(let indent, let text):
            listItem(marker: indent == 0 ? "•" : "◦", indent: indent, text: text)
        case .numbered(let indent, let number, let text):
            listItem(marker: "\(number).", indent: indent, text: text)
        case .code(let language, let text):
            codeBlock(language: language, text: text)
        case .quote(let text):
            HStack(alignment: .top, spacing: 10) {
                Capsule().fill(Ink.activeRule).frame(width: 2)
                Text(Self.inline(text)).foregroundStyle(Ink.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
        case .rule:
            QuickPanelHairline().padding(.vertical, 4)
        }
    }

    private func listItem(marker: String, indent: Int, text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(marker)
                .monospacedDigit()
                .foregroundStyle(Ink.secondary)
                .frame(minWidth: Self.markerWidth, alignment: .trailing)
                .accessibilityHidden(true)
            Text(Self.inline(text))
        }
        .padding(.leading, CGFloat(indent) * Self.indentStep)
    }

    private func codeBlock(language: String, text: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if !language.isEmpty {
                Text(language)
                    .panelText(.caption)
                    .foregroundStyle(Ink.tertiary)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                Text(text)
                    .panelText(.code)
                    .foregroundStyle(Ink.primary)
                    .lineSpacing(2)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: PascalMetrics.controlCornerRadius, style: .continuous)
                .fill(Ink.pane)
        )
        .overlay(
            RoundedRectangle(cornerRadius: PascalMetrics.controlCornerRadius, style: .continuous)
                .strokeBorder(Ink.subtleRule, lineWidth: 0.5)
        )
    }

    /// Inline Markdown: bold in the title tier, code in SF Mono (`PanelText.code`) on the `header` ground, links
    /// in blue and underlined so they do not rely on colour alone.
    static func inline(_ text: String) -> AttributedString {
        var value =
            (try? AttributedString(
                markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(text)
        for run in value.runs {
            guard let intent = run.inlinePresentationIntent else { continue }
            if intent.contains(.code) {
                value[run.range].font = PanelText.code.font()
                value[run.range].foregroundColor = Ink.title
                value[run.range].backgroundColor = Ink.header
            }
            if intent.contains(.stronglyEmphasized) {
                value[run.range].foregroundColor = Ink.title
            }
        }
        for run in value.runs where run.link != nil {
            value[run.range].foregroundColor = Ink.cyan
            value[run.range].underlineStyle = .single
        }
        return value
    }
}
