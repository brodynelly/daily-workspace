import DailyCore
import Foundation

/// Vault search: note names and contents, read under the scope it is given. The default, `VaultScope.standard`,
/// leaves out archive, templates, generated automation, raw ingest, `_`-prefixed and hidden paths, nested
/// repositories, symbolic links and generated boards. The Notes browser passes `VaultScope.browse`, which lists
/// all but hidden paths, nested repositories and symbolic links.
@MainActor
final class VaultSearchModel: ObservableObject {
    /// The last finished read of the current vault; nil before the first one.
    @Published private(set) var index: ScopedVaultIndex?
    @Published private(set) var isScanning = false
    private(set) var root: URL?

    /// Bumped by every refresh. A read started under an older value is discarded.
    private var generation = 0
    private let scope: VaultScope
    private var cached: (query: String, notes: [IndexedNote])?

    init(scope: VaultScope = .standard) {
        self.scope = scope
    }

    var scopeForTests: VaultScope { scope }

    /// Reads the vault at `root` again off the main actor (nil forgets the index). A read for another vault, or
    /// one overtaken by a newer refresh, is dropped.
    func refresh(root: URL?) async {
        generation += 1
        let generation = generation
        if root?.standardizedFileURL != self.root?.standardizedFileURL {
            index = nil
            cached = nil
        }
        self.root = root
        guard let root else {
            isScanning = false
            return
        }
        isScanning = true
        let scope = scope
        let scanned = await Task.detached(priority: .userInitiated) { VaultIndex.scan(root: root, scope: scope) }
            .value
        guard generation == self.generation else { return }
        isScanning = false
        guard !Task.isCancelled else { return }
        index = scanned
        cached = nil
    }

    /// The in-scope notes whose path or text holds every word of `query`, in path order; all of them for an
    /// empty query.
    func results(for query: String) -> [IndexedNote] {
        guard let index else { return [] }
        if let cached, cached.query == query { return cached.notes }
        let notes = VaultIndex.search(query, in: index.notes)
        cached = (query, notes)
        return notes
    }
}

/// One line of a note's prose for a search result: the line that holds the first matching word, else the note's
/// first line of prose. Front matter, heading marks and list marks are left out and whitespace is collapsed.
/// This is prose, so it may be shortened (with "…"); a note's path never is.
enum SearchExcerpt {
    static let maxLength = 140
    /// Characters kept before a match that sits further along a long line.
    static let leadingContext = 36

    static func make(text: String, query: String) -> String {
        let terms = query.split(whereSeparator: \.isWhitespace).map(String.init)
        var firstHeading: String?
        var firstProse: String?
        for source in body(of: text).split(whereSeparator: \.isNewline) {
            let line = clean(source)
            guard !line.isEmpty else { continue }
            if let match = terms.lazy.compactMap({ line.range(of: $0, options: [.caseInsensitive]) }).first {
                return window(line, around: match)
            }
            if isHeading(source) {
                if firstHeading == nil { firstHeading = line }
            } else if firstProse == nil {
                if terms.isEmpty { return shorten(line) }
                firstProse = line
            }
        }
        return shorten(firstProse ?? firstHeading ?? "")
    }

    /// The note without its front matter block.
    static func body(of text: String) -> Substring {
        let opening = text.firstIndex(where: \.isNewline)
        guard let opening else { return Substring(text) }
        let firstLine = text[..<opening]
        guard firstLine == "---" || firstLine == "\u{FEFF}---" else { return Substring(text) }

        var start = text.index(after: opening)
        while start < text.endIndex {
            let end = text[start...].firstIndex(where: \.isNewline) ?? text.endIndex
            let line = text[start..<end]
            let next = end == text.endIndex ? end : text.index(after: end)
            if line == "---" || line == "..." { return text[next...] }
            start = next
        }
        return Substring(text)
    }

    private static let marks = try? NSRegularExpression(
        pattern: #"^\s*(#{1,6}\s+|[-*+]\s+(\[[ xX]\]\s+)?|\d+[.)]\s+|>\s*)"#)

    /// A line without its Markdown block mark and emphasis or code marks, whitespace collapsed.
    static func clean(_ line: Substring) -> String {
        var text = String(line)
        if let marks, let match = marks.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
            let range = Range(match.range, in: text)
        {
            text.removeSubrange(range)
        }
        for mark in ["**", "__", "`"] { text = text.replacingOccurrences(of: mark, with: "") }
        return text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static func isHeading(_ line: Substring) -> Bool {
        line.drop { $0 == " " || $0 == "\t" }.hasPrefix("#")
    }

    private static func window(_ line: String, around match: Range<String.Index>) -> String {
        let offset = line.distance(from: line.startIndex, to: match.lowerBound)
        guard offset > maxLength - leadingContext else { return shorten(line) }
        var start = line.index(match.lowerBound, offsetBy: -leadingContext)
        if let space = line[start..<match.lowerBound].firstIndex(of: " ") { start = line.index(after: space) }
        return "…" + shorten(String(line[start...]))
    }

    private static func shorten(_ text: String) -> String {
        guard text.count > maxLength else { return text }
        let cut = text.prefix(maxLength)
        let word = cut.lastIndex(of: " ").map { cut[..<$0] } ?? cut
        return word.trimmingCharacters(in: .whitespaces) + "…"
    }
}
