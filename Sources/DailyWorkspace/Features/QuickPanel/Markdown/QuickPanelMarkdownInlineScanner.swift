import Foundation

/// One pass over a block's characters. Each construct either emits its runs and returns the index after it, or
/// returns nil and the character is emitted as text.
///
/// Work stays about linear on any input: brackets are paired once up front, a closing-mark search that reaches the
/// end of its range without a match is remembered so no later search of that kind repeats it, and a bare web
/// address is scanned at most `searchLimit` characters.
final class QuickPanelInlineScanner {
    typealias Style = QuickPanelMarkdownInline.Style
    typealias Kind = QuickPanelMarkdownInline.Kind

    struct Context {
        let style: Style
        let kind: Kind
        let depth: Int

        func adding(_ added: Style) -> Context { Context(style: style.union(added), kind: kind, depth: depth + 1) }
    }

    /// `[text](destination)`: the text's character range and the destination as written.
    struct LinkParts {
        let text: Range<Int>
        let destination: String
        let next: Int
    }

    /// A kind of closing-mark search within a range ending at `end`.
    struct Search: Hashable {
        let mark: Character
        let count: Int
        let end: Int
    }

    /// Nesting deeper than this is shown as text.
    static let maxDepth = 12
    /// How far a bare web address is scanned.
    static let searchLimit = 4_000

    let chars: [Character]
    private(set) var runs: [QuickPanelMarkdownInline.Run] = []
    /// The partner of each `[` and `(` that closes, by index.
    private let partners: [Int: Int]
    /// For each search, the earliest start known to find nothing before its end.
    private var failed: [Search: Int] = [:]

    init(_ chars: [Character]) {
        self.chars = chars
        partners = Self.pairs(chars)
    }

    func parse(_ range: Range<Int>, _ context: Context) {
        var index = range.lowerBound
        while index < range.upperBound {
            if context.depth < Self.maxDepth, let next = structure(at: index, end: range.upperBound, context) {
                index = next
            } else {
                emit(String(chars[index]), context.style, context.kind)
                index += 1
            }
        }
    }

    private func structure(at index: Int, end: Int, _ context: Context) -> Int? {
        switch chars[index] {
        case "\\": return escape(at: index, end: end, context)
        case "`": return codeSpan(at: index, end: end, context)
        case "!": return embed(at: index, end: end, context)
        case "[": return wikiLink(at: index, end: end, context) ?? link(at: index, end: end, context)
        case "*", "_": return emphasis(at: index, end: end, context)
        case "~", "=": return pair(at: index, end: end, context)
        case "#", "h", "<": return context.kind == .text ? bare(at: index, end: end, context) : nil
        default: return nil
        }
    }

    private func emit(_ text: String, _ style: Style, _ kind: Kind) {
        guard !text.isEmpty else { return }
        if kind != .embed, let last = runs.last, last.style == style, last.kind == kind {
            runs[runs.count - 1].text += text
        } else {
            runs.append(.init(text: text, style: style, kind: kind))
        }
    }

    private func escape(at index: Int, end: Int, _ context: Context) -> Int? {
        guard index + 1 < end else { return nil }
        let next = chars[index + 1]
        guard next.isASCII, next.isPunctuation || next.isSymbol else { return nil }
        emit(String(next), context.style, context.kind)
        return index + 2
    }

    /// A code span closes at the next run of exactly as many backticks; an unclosed run stays text.
    private func codeSpan(at index: Int, end: Int, _ context: Context) -> Int? {
        let count = runLength(at: index, end: end)
        guard let close = codeClose(from: index + count, count: count, end: end) else {
            emit(String(repeating: "`", count: count), context.style, context.kind)
            return index + count
        }
        emit(String(chars[(index + count)..<close]), context.style.union(.code), context.kind)
        return close + count
    }

    private func embed(at index: Int, end: Int, _ context: Context) -> Int? {
        guard index + 1 < end, chars[index + 1] == "[" else { return nil }
        if index + 2 < end, chars[index + 2] == "[", let close = find("]", "]", from: index + 3, end: end) {
            let target = QuickPanelMarkdownInline.wikiParts(String(chars[(index + 3)..<close])).target
            guard !target.isEmpty else { return nil }
            emit(target, context.style, .embed)
            return close + 2
        }
        guard let parts = linkParts(at: index + 1, end: end) else { return nil }
        let alt = String(chars[parts.text])
        let name = alt.isEmpty ? (parts.destination as NSString).lastPathComponent : alt
        guard !name.isEmpty else { return nil }
        emit(name, context.style, .embed)
        return parts.next
    }

    private func wikiLink(at index: Int, end: Int, _ context: Context) -> Int? {
        guard index + 1 < end, chars[index + 1] == "[", let close = find("]", "]", from: index + 2, end: end) else {
            return nil
        }
        let parts = QuickPanelMarkdownInline.wikiParts(String(chars[(index + 2)..<close]))
        guard !parts.display.isEmpty else { return nil }
        emit(parts.display, context.style, .wiki(parts.target))
        return close + 2
    }

    private func link(at index: Int, end: Int, _ context: Context) -> Int? {
        guard let parts = linkParts(at: index, end: end) else { return nil }
        let url = QuickPanelMarkdownInline.webURL(parts.destination)
        if parts.text.isEmpty {
            emit(parts.destination, context.style, .link(url))
        } else {
            parse(parts.text, Context(style: context.style, kind: .link(url), depth: context.depth + 1))
        }
        return parts.next
    }

    private func linkParts(at index: Int, end: Int) -> LinkParts? {
        guard let close = partners[index], close + 1 < end, chars[close + 1] == "(",
            let paren = partners[close + 1], paren < end
        else { return nil }
        var destination = String(chars[(close + 2)..<paren]).trimmingCharacters(in: .whitespaces)
        if destination.hasPrefix("<"), let bracket = destination.firstIndex(of: ">") {
            destination = String(destination[destination.index(after: destination.startIndex)..<bracket])
        } else if let space = destination.firstIndex(where: \.isWhitespace) {
            destination = String(destination[..<space])
        }
        return LinkParts(text: (index + 1)..<close, destination: destination, next: paren + 1)
    }

    /// `*italic*`, `**bold**`, `***both***` (or with `_`, never inside a word). An unmatched run stays text.
    private func emphasis(at index: Int, end: Int, _ context: Context) -> Int? {
        let mark = chars[index]
        let length = runLength(at: index, end: end)
        guard length <= 3, index + length < end, !chars[index + length].isWhitespace,
            mark == "*" || index == 0 || !Self.isWord(chars[index - 1]),
            let close = emphasisClose(mark: mark, count: length, from: index + length, end: end)
        else {
            emit(String(repeating: String(mark), count: length), context.style, context.kind)
            return index + length
        }
        let style: Style = length == 1 ? .italic : length == 2 ? .bold : [.bold, .italic]
        parse((index + length)..<close, context.adding(style))
        return close + length
    }

    /// `~~strike~~` and `==highlight==`. A lone `~` or `=` is text.
    private func pair(at index: Int, end: Int, _ context: Context) -> Int? {
        let mark = chars[index]
        let length = runLength(at: index, end: end)
        guard length == 2, index + 2 < end, !chars[index + 2].isWhitespace,
            let close = pairClose(mark: mark, from: index + 2, end: end)
        else {
            emit(String(repeating: String(mark), count: length), context.style, context.kind)
            return index + length
        }
        parse((index + 2)..<close, context.adding(mark == "~" ? .strike : .highlight))
        return close + 2
    }

    /// `#tags`, `<https://…>` autolinks and bare web addresses.
    private func bare(at index: Int, end: Int, _ context: Context) -> Int? {
        let previous: Character? = index > 0 ? chars[index - 1] : nil
        switch chars[index] {
        case "#": return tag(at: index, end: end, previous: previous, context)
        case "<": return autolink(at: index, end: end, context)
        default: return webAddress(at: index, end: end, previous: previous, context)
        }
    }
}

/// Tags, web addresses, and the searches the constructs share.
extension QuickPanelInlineScanner {
    /// Obsidian's tag: letters, digits, `_`, `-` and `/`, not only digits, not inside a word.
    private func tag(at index: Int, end: Int, previous: Character?, _ context: Context) -> Int? {
        if let previous, Self.isWord(previous) || "#&/".contains(previous) { return nil }
        var next = index + 1
        while next < end, Self.isWord(chars[next]) || "_-/".contains(chars[next]) { next += 1 }
        let name = chars[(index + 1)..<next]
        guard name.contains(where: { !$0.isNumber && $0 != "/" }) else { return nil }
        emit(String(chars[index..<next]), context.style, .tag)
        return next
    }

    private func autolink(at index: Int, end: Int, _ context: Context) -> Int? {
        guard let close = find(">", nil, from: index + 1, end: end) else { return nil }
        let text = String(chars[(index + 1)..<close])
        guard !text.contains(where: \.isWhitespace), let url = QuickPanelMarkdownInline.webURL(text) else {
            return nil
        }
        emit(text, context.style, .link(url))
        return close + 1
    }

    /// `https://…` up to whitespace (at most `searchLimit` characters), without trailing punctuation or a `)` that
    /// opened before it, as in `(see https://example.com)`.
    private func webAddress(at index: Int, end: Int, previous: Character?, _ context: Context) -> Int? {
        if let previous, Self.isWord(previous) { return nil }
        let head = String(chars[index..<min(end, index + 8)])
        guard head.hasPrefix("https://") || head.hasPrefix("http://") else { return nil }
        let limit = min(end, index + Self.searchLimit)
        var next = index
        var opens = 0
        var closes = 0
        while next < limit, !chars[next].isWhitespace, !"<>\"".contains(chars[next]) {
            if chars[next] == "(" { opens += 1 }
            if chars[next] == ")" { closes += 1 }
            next += 1
        }
        while next > index {
            let last = chars[next - 1]
            if ".,:;!?'*_~".contains(last) {
                next -= 1
            } else if last == ")", closes > opens {
                closes -= 1
                next -= 1
            } else {
                break
            }
        }
        let text = String(chars[index..<next])
        guard let url = QuickPanelMarkdownInline.webURL(text), url.host?.isEmpty == false else { return nil }
        emit(text, context.style, .link(url))
        return next
    }

    /// Where the last `count` marks of the closing run start. A run of three closes one or two marks as well.
    private func emphasisClose(mark: Character, count: Int, from start: Int, end: Int) -> Int? {
        let search = Search(mark: mark, count: count, end: end)
        if let known = failed[search], start >= known { return nil }
        var index = start
        while index < end {
            let character = chars[index]
            if character == "\\" || character == "`" {
                index = skip(at: index, end: end)
                continue
            }
            guard character == mark else {
                index += 1
                continue
            }
            let after = index + runLength(at: index, end: end)
            let length = after - index
            if length == count || length == 3, !chars[index - 1].isWhitespace,
                mark == "*" || after >= end || !Self.isWord(chars[after])
            {
                return after - count
            }
            index = after
        }
        return fail(search, from: start)
    }

    private func pairClose(mark: Character, from start: Int, end: Int) -> Int? {
        let search = Search(mark: mark, count: 2, end: end)
        if let known = failed[search], start >= known { return nil }
        var index = start
        while index < end {
            let character = chars[index]
            if character == "\\" || character == "`" {
                index = skip(at: index, end: end)
            } else if character == mark {
                let length = runLength(at: index, end: end)
                if length == 2, !chars[index - 1].isWhitespace { return index }
                index += length
            } else {
                index += 1
            }
        }
        return fail(search, from: start)
    }

    /// The index after a backslash escape or a code span at `index` (or after its unmatched backticks).
    private func skip(at index: Int, end: Int) -> Int {
        guard chars[index] == "`" else { return index + 2 }
        let count = runLength(at: index, end: end)
        return codeClose(from: index + count, count: count, end: end).map { $0 + count } ?? index + count
    }

    private func codeClose(from start: Int, count: Int, end: Int) -> Int? {
        let search = Search(mark: "`", count: count, end: end)
        if let known = failed[search], start >= known { return nil }
        var index = start
        while index < end {
            guard chars[index] == "`" else {
                index += 1
                continue
            }
            let length = runLength(at: index, end: end)
            if length == count { return index }
            index += length
        }
        return fail(search, from: start)
    }

    /// The first `first` (followed by `second`, when given) at or after `start`.
    private func find(_ first: Character, _ second: Character?, from start: Int, end: Int) -> Int? {
        let search = Search(mark: first, count: second == nil ? -1 : -2, end: end)
        if let known = failed[search], start >= known { return nil }
        let last = second == nil ? end : end - 1
        var index = start
        while index < last {
            if chars[index] == first, second.map({ chars[index + 1] == $0 }) ?? true { return index }
            index += 1
        }
        return fail(search, from: start)
    }

    /// Remembers that `search` finds nothing from `start` to its end, and returns nil.
    private func fail(_ search: Search, from start: Int) -> Int? {
        failed[search] = min(failed[search] ?? start, start)
        return nil
    }

    private func runLength(at index: Int, end: Int) -> Int {
        var next = index
        while next < end, chars[next] == chars[index] { next += 1 }
        return next - index
    }

    /// Each `[` and `(` paired with the bracket that closes it, counting nested pairs and skipping escaped ones.
    private static func pairs(_ chars: [Character]) -> [Int: Int] {
        var partners: [Int: Int] = [:]
        var squares: [Int] = []
        var rounds: [Int] = []
        var index = 0
        while index < chars.count {
            switch chars[index] {
            case "\\": index += 1
            case "[": squares.append(index)
            case "(": rounds.append(index)
            case "]": if let open = squares.popLast() { partners[open] = index }
            case ")": if let open = rounds.popLast() { partners[open] = index }
            default: break
            }
            index += 1
        }
        return partners
    }

    private static func isWord(_ character: Character) -> Bool {
        character.isLetter || character.isNumber
    }
}
