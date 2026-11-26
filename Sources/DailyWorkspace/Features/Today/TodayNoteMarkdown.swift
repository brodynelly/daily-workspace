import SwiftUI

/// One line of a daily note's preview, as Markdown reads it. Pure, so it can be tested without a view. A checkbox
/// is drawn as the note writes it and never read as a task or a status.
enum TodayNoteBlock: Equatable {
    enum Marker: Equatable {
        case bullet
        case number(String)
        case checkbox(checked: Bool)
    }

    case heading(level: Int, text: String)
    case item(depth: Int, marker: Marker, text: String)
    case quote(String)
    case paragraph(String)
    case blank

    /// The blocks of `lines`, one per line; consecutive blank lines fold into one.
    static func blocks(_ lines: [String]) -> [TodayNoteBlock] {
        var blocks: [TodayNoteBlock] = []
        for line in lines {
            let block = parse(line)
            if block == .blank, blocks.last == .blank { continue }
            blocks.append(block)
        }
        return blocks
    }

    static func parse(_ line: String) -> TodayNoteBlock {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { return .blank }
        if let heading = trimmed.firstMatch(of: #/^(#{1,6})\s+(.*)$/#) {
            return .heading(level: heading.1.count, text: String(heading.2))
        }
        if trimmed.hasPrefix(">") {
            return .quote(String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces))
        }
        let depth = indentation(of: line) / 2
        if let task = trimmed.firstMatch(of: #/^[-*+]\s+\[([ xX])\]\s*(.*)$/#) {
            return .item(depth: depth, marker: .checkbox(checked: task.1 != " "), text: String(task.2))
        }
        if let bullet = trimmed.firstMatch(of: #/^[-*+]\s+(.*)$/#) {
            return .item(depth: depth, marker: .bullet, text: String(bullet.1))
        }
        if let number = trimmed.firstMatch(of: #/^(\d{1,3}[.)])\s+(.*)$/#) {
            return .item(depth: depth, marker: .number(String(number.1)), text: String(number.2))
        }
        return .paragraph(trimmed)
    }

    /// Leading spaces, with a tab counted as four.
    private static func indentation(of line: String) -> Int {
        var count = 0
        for character in line {
            if character == " " {
                count += 1
            } else if character == "\t" {
                count += 4
            } else {
                break
            }
        }
        return count
    }
}

/// The preview lines rendered: headings in weight, list items with their markers and nesting, quotes in the muted
/// ink, inline Markdown (bold, italics, code, web links) kept. Read-only and selectable.
struct TodayNoteRendered: View {
    let lines: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s1) {
            ForEach(Array(TodayNoteBlock.blocks(lines).enumerated()), id: \.offset) { _, block in
                view(for: block)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .textSelection(.enabled)
    }

    @ViewBuilder private func view(for block: TodayNoteBlock) -> some View {
        switch block {
        case .heading(let level, let text):
            inline(text, role: level == 1 ? .sectionTitle : .bodyStrong)
                .foregroundStyle(Theme.ink)
                .padding(.top, Space.s1)
                .accessibilityAddTraits(.isHeader)
        case .item(let depth, let marker, let text):
            HStack(alignment: .firstTextBaseline, spacing: Space.s1Half) {
                markerView(marker)
                inline(text).foregroundStyle(Theme.inkBody)
            }
            .padding(.leading, CGFloat(depth) * Space.s4)
        case .quote(let text):
            inline(text)
                .foregroundStyle(Theme.inkMuted)
                .padding(.leading, Space.s2)
                .overlay(alignment: .leading) {
                    Rectangle().fill(Theme.separator).frame(width: Metrics.markStroke).accessibilityHidden(true)
                }
        case .paragraph(let text):
            inline(text).foregroundStyle(Theme.inkBody)
        case .blank:
            Color.clear.frame(height: Space.s1)
        }
    }

    private func inline(_ text: String, role: TextRole = .body) -> some View {
        Text(Self.attributed(text))
            .textRole(role, lineBox: false)
            .tint(Theme.accentText)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private func markerView(_ marker: TodayNoteBlock.Marker) -> some View {
        switch marker {
        case .bullet:
            Text(verbatim: "•").textRole(.body, lineBox: false).foregroundStyle(Theme.inkMuted)
        case .number(let number):
            Text(verbatim: number).textRole(.body, lineBox: false).foregroundStyle(Theme.inkMuted).monospacedDigit()
        case .checkbox(let checked):
            Image(systemName: checked ? "checkmark.square" : "square")
                .font(.system(size: TextRole.body.size))
                .foregroundStyle(Theme.inkMuted)
                .accessibilityLabel(checked ? "Checked box" : "Empty box")
        }
    }

    /// Inline Markdown as Projects renders note prose (`ProjectDetailCard.renderMarkdown`): only web links stay
    /// actionable; `file:`, `mailto:` and custom-scheme links read as plain text, so the preview never opens an
    /// untrusted location.
    static func attributed(_ text: String) -> AttributedString {
        ProjectDetailCard.renderMarkdown(text)
    }
}
