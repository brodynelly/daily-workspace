import Foundation

/// The Markdown headings of a note and insertion under one of them, for the Assistant's `add_under_heading` and
/// daily-log capture. Insertion only ever adds lines: every byte of the note is kept, in order, so the change
/// reviews as a pure addition and never rewrites what Brody wrote.
public enum NoteSections {
    /// One ATX heading (`## Log`) outside front matter and fenced code.
    public struct Heading: Equatable, Sendable {
        /// 1 for `#`, up to 6.
        public let level: Int
        /// The heading text, trimmed, without its `#` marks.
        public let title: String
        /// Index of the heading's line in the note's `\n`-separated lines.
        public let line: Int
    }

    /// Why a block could not be placed under a heading.
    public enum Failure: Error, Equatable, Sendable {
        /// No heading has that title; `available` lists the note's headings in order.
        case notFound(available: [String])
        /// More than one heading has that title.
        case ambiguous(count: Int)
    }

    /// The note's headings in order. Front matter and fenced code blocks are skipped.
    public static func headings(in text: String) -> [Heading] {
        var lines = rawLines(text).map(stripCarriageReturn)
        // Ignore a UTF-8 BOM for Markdown syntax only. Insertion calculates offsets from the original lines.
        if lines.first?.unicodeScalars.first == "\u{FEFF}" {
            lines[0] = String(lines[0].unicodeScalars.dropFirst())
        }
        var headings: [Heading] = []
        var fence: (marker: Character, length: Int)?
        var index = 0
        if lines.first == "---", let end = lines.dropFirst().firstIndex(where: { $0 == "---" || $0 == "..." }) {
            index = end + 1
        }
        while index < lines.count {
            let line = lines[index]
            // Fences, like headings, may be indented by up to three spaces; four make an indented code line.
            let indented = line.prefix { $0 == " " }.count > 3
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if let open = fence {
                if !indented, closes(trimmed, open) { fence = nil }
            } else if !indented, let opening = fenceOpening(trimmed) {
                fence = opening
            } else if let heading = heading(line, at: index) {
                headings.append(heading)
            }
            index += 1
        }
        return headings
    }

    /// `text` with `block` added as the last lines of the section under `heading` (before the next heading of the
    /// same or a higher level, and before the section's trailing blank lines). `block` must already use the note's
    /// line endings. `heading` may include its `#` marks; matching ignores case and surrounding spaces.
    public static func inserting(_ block: String, under heading: String, in text: String) throws -> String {
        let wanted = normalizedTitle(heading)
        let all = headings(in: text)
        let matches = all.filter { normalizedTitle($0.title) == wanted }
        guard let target = matches.first else { throw Failure.notFound(available: all.map(\.title)) }
        guard matches.count == 1 else { throw Failure.ambiguous(count: matches.count) }
        let lines = rawLines(text)
        let next = all.first { $0.line > target.line && $0.level <= target.level }?.line ?? lines.count
        var last = target.line
        for index in (target.line + 1)..<next
        where !stripCarriageReturn(lines[index]).trimmingCharacters(in: .whitespaces).isEmpty {
            last = index
        }
        return inserting(block, afterLine: last, of: lines, in: text)
    }

    /// `block` inserted after line `index`, by UTF-8 offset, so every original byte is kept exactly.
    private static func inserting(_ block: String, afterLine index: Int, of lines: [String], in text: String) -> String
    {
        var offset = 0
        for line in lines[...index] { offset += line.utf8.count + 1 }
        var bytes = Array(text.utf8)
        var insertion = Array(block.utf8)
        if offset > bytes.count {
            // The line is the note's last and has no line ending: end it first, the way the note ends lines.
            offset = bytes.count
            insertion = Array((text.contains("\r\n") ? "\r\n" : "\n").utf8) + insertion
            if block.unicodeScalars.last == "\n" {
                insertion.removeLast(block.hasSuffix("\r\n") ? 2 : 1)
            }
        }
        bytes.insert(contentsOf: insertion, at: offset)
        // Both parts are valid UTF-8, so decoding is lossless; unlike String(bytes:encoding:) it keeps a leading BOM.
        // swiftlint:disable:next optional_data_string_conversion
        return String(decoding: bytes, as: UTF8.self)
    }

    /// The `## Title` line a missing heading is added with.
    public static func headingLine(_ heading: String, level: Int = 2) -> String {
        String(repeating: "#", count: min(max(level, 1), 6)) + " " + displayTitle(heading)
    }

    /// The marker and length of a code fence that `line` (trimmed) opens: three or more backticks or tildes.
    private static func fenceOpening(_ line: String) -> (marker: Character, length: Int)? {
        guard let marker = line.first, marker == "`" || marker == "~" else { return nil }
        let length = line.prefix { $0 == marker }.count
        return length >= 3 ? (marker, length) : nil
    }

    /// True when `line` (trimmed) closes `fence`: at least as many of the same marker and nothing else.
    private static func closes(_ line: String, _ fence: (marker: Character, length: Int)) -> Bool {
        let length = line.prefix { $0 == fence.marker }.count
        return length >= fence.length && line.dropFirst(length).allSatisfy(\.isWhitespace)
    }

    /// `heading` without `#` marks and surrounding spaces.
    public static func displayTitle(_ heading: String) -> String {
        var title = heading.trimmingCharacters(in: .whitespaces)
        while title.hasPrefix("#") { title.removeFirst() }
        return title.trimmingCharacters(in: .whitespaces)
    }

    private static func normalizedTitle(_ heading: String) -> String {
        displayTitle(heading).lowercased()
    }

    private static func heading(_ line: String, at index: Int) -> Heading? {
        // Up to three leading spaces are allowed; four make an indented code block.
        let indent = line.prefix { $0 == " " }.count
        guard indent <= 3 else { return nil }
        let body = line.dropFirst(indent)
        guard body.hasPrefix("#") else { return nil }
        let level = body.prefix { $0 == "#" }.count
        guard level <= 6 else { return nil }
        let rest = body.dropFirst(level)
        guard rest.isEmpty || rest.first == " " || rest.first == "\t" else { return nil }
        var title = rest.trimmingCharacters(in: .whitespaces)
        // A closing sequence of #s is not part of the title (`## Log ##`).
        if title.allSatisfy({ $0 == "#" }) {
            title = ""
        } else {
            title = title.replacingOccurrences(of: #"\s+#+$"#, with: "", options: .regularExpression)
        }
        return Heading(level: level, title: title, line: index)
    }

    /// `text` split at every LF scalar, each line keeping a CR before it. Scalars, not Characters: "\r\n" is one
    /// Character, so Character-based splitting would miss CRLF line ends on some platforms.
    static func rawLines(_ text: String) -> [String] {
        text.unicodeScalars.split(separator: "\n", omittingEmptySubsequences: false).map {
            String(String.UnicodeScalarView($0))
        }
    }

    private static func stripCarriageReturn(_ line: String) -> String {
        line.unicodeScalars.last == "\r" ? String(line.unicodeScalars.dropLast()) : line
    }
}
