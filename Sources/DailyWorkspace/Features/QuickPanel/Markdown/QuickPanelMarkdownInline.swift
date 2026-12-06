import Foundation

/// Inline Markdown in a `QuickPanelMarkdownDocument` block, as styled runs: bold, italic, strike, `code`, links,
/// Obsidian wiki links (`[[note|alias]]`), `#tags`, `==highlight==`, and images or embeds as chips named by their
/// file, never loaded. Only Markdown syntax is removed (a backslash escape shows its character); the words are kept
/// exactly as written, and a mark that never closes stays text. Past `limit` characters a block is plain text, and
/// the scanner never searches the same span twice, so a pathological line costs about linear time.
enum QuickPanelMarkdownInline {
    struct Style: OptionSet, Hashable, Sendable {
        let rawValue: Int
        static let bold = Style(rawValue: 1 << 0)
        static let italic = Style(rawValue: 1 << 1)
        static let strike = Style(rawValue: 1 << 2)
        static let code = Style(rawValue: 1 << 3)
        static let highlight = Style(rawValue: 1 << 4)
    }

    enum Kind: Hashable, Sendable {
        case text
        /// A Markdown link. `url` is set only for web and mail links, the only ones the panel opens on a click.
        case link(URL?)
        /// An Obsidian wiki link to its target, shown by its alias. It is not followed from here.
        case wiki(String)
        case tag
        /// An image or embed, shown as a chip with its name. Never loaded.
        case embed
    }

    struct Run: Equatable, Sendable {
        var text: String
        var style: Style = []
        var kind: Kind = .text
    }

    static let webSchemes: Set<String> = ["http", "https", "mailto"]
    /// Characters of one block parsed as inline Markdown; the rest is shown as plain text.
    static let limit = 20_000

    static func parse(_ text: String) -> [Run] {
        let head = text.prefix(limit)
        let scanner = QuickPanelInlineScanner(Array(head))
        scanner.parse(0..<scanner.chars.count, .init(style: [], kind: .text, depth: 0))
        var runs = scanner.runs
        if head.endIndex < text.endIndex {
            let rest = String(text[head.endIndex...])
            if let last = runs.last, last.style.isEmpty, last.kind == .text {
                runs[runs.count - 1].text += rest
            } else {
                runs.append(Run(text: rest))
            }
        }
        return runs
    }

    /// The text a reader sees: the runs' characters without Markdown syntax.
    static func plainText(_ text: String) -> String {
        parse(text).map(\.text).joined()
    }

    /// A link the panel may open: web or mail only, never a file or app URL.
    static func webURL(_ text: String) -> URL? {
        guard let url = URL(string: text), let scheme = url.scheme?.lowercased(), webSchemes.contains(scheme) else {
            return nil
        }
        return url
    }

    /// `target|alias` (a table cell writes `target\|alias`): the target, and the alias, or else the target, to show.
    static func wikiParts(_ inner: String) -> (target: String, display: String) {
        guard let bar = inner.firstIndex(of: "|") else { return (inner, inner) }
        var target = inner[..<bar]
        if target.hasSuffix("\\") { target = target.dropLast() }
        let alias = String(inner[inner.index(after: bar)...])
        return (String(target), alias.isEmpty ? String(target) : alias)
    }

    private static let imageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "gif", "svg", "webp", "heic", "bmp", "tif", "tiff", "avif",
    ]
    private static let audioExtensions: Set<String> = ["mp3", "m4a", "wav", "ogg", "flac", "aac", "3gp"]
    private static let videoExtensions: Set<String> = ["mp4", "mov", "mkv", "avi", "ogv", "webm"]

    /// The SF Symbol for an embed's chip, from its file extension.
    static func embedSymbol(for name: String) -> String {
        let pathExtension = (name as NSString).pathExtension.lowercased()
        if imageExtensions.contains(pathExtension) { return "photo" }
        if pathExtension == "pdf" { return "doc.richtext" }
        if audioExtensions.contains(pathExtension) { return "waveform" }
        if videoExtensions.contains(pathExtension) { return "film" }
        return "doc.text"
    }
}
