import Foundation

/// Why a document could not be read as a feed.
public enum FeedParseError: Error, Equatable, Sendable {
    /// Not XML, or XML whose root is not `rss`, `feed` or `rdf:RDF`.
    case notAFeed
    case malformed(line: Int)
}

/// A parsed feed: its entries, and how many items were skipped (no title, or no usable identity).
public struct ParsedFeed: Equatable, Sendable {
    public var entries: [FeedEntry]
    public var skipped: Int
}

/// Reads RSS 2.0, RSS 1.0 (RDF) and Atom into `FeedEntry` values. External entities are never resolved, text is
/// stripped of markup and bounded, and only `http`/`https` links survive. At most `limit` entries are kept.
public enum FeedParser {
    public static let summaryLimit = 320
    public static let titleLimit = 200

    public static func parse(_ data: Data, sourceID: String, limit: Int = 50) throws -> ParsedFeed {
        let delegate = Delegate()
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.shouldProcessNamespaces = true
        parser.delegate = delegate
        let ok = parser.parse()
        guard delegate.sawFeedRoot else { throw FeedParseError.notAFeed }
        // A truncated or broken document is a failed read, so the last complete read stays in use.
        guard ok, parser.parserError == nil else { throw FeedParseError.malformed(line: parser.lineNumber) }

        var entries: [FeedEntry] = []
        var seen = Set<String>()
        var skipped = 0
        for item in delegate.items {
            guard entries.count < limit else { break }
            guard let entry = entry(from: item, sourceID: sourceID), seen.insert(entry.id).inserted else {
                skipped += 1
                continue
            }
            entries.append(entry)
        }
        return ParsedFeed(entries: entries, skipped: skipped)
    }

    private static func entry(from item: RawItem, sourceID: String) -> FeedEntry? {
        let title = FeedText.plain(item.title, limit: titleLimit)
        guard !title.isEmpty else { return nil }
        let link = webURL(item.link)
        let candidates = [item.guid, item.link, title].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        let identity = candidates.first(where: { !$0.isEmpty }) ?? title
        let summary = FeedText.plain(item.summary, limit: summaryLimit)
        return FeedEntry(
            id: "\(sourceID)|\(identity)", sourceID: sourceID, title: title, link: link,
            summary: summary.isEmpty ? FeedText.plain(item.content, limit: summaryLimit) : summary,
            published: FeedDate.parse(item.date))
    }

    static func webURL(_ text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(),
            scheme == "https" || scheme == "http", url.host?.isEmpty == false
        else { return nil }
        return url
    }

    enum RawField: Sendable {
        case title, link, guid, summary, content, date
    }

    struct RawItem {
        var title = ""
        var link = ""
        var guid = ""
        var summary = ""
        var content = ""
        var date = ""

        subscript(field: RawField) -> String {
            get {
                switch field {
                case .title: return title
                case .link: return link
                case .guid: return guid
                case .summary: return summary
                case .content: return content
                case .date: return date
                }
            }
            set {
                switch field {
                case .title: title = newValue
                case .link: link = newValue
                case .guid: guid = newValue
                case .summary: summary = newValue
                case .content: content = newValue
                case .date: date = newValue
                }
            }
        }
    }

    /// SAX state: which item is open and which of its fields is collecting characters.
    private final class Delegate: NSObject, XMLParserDelegate {
        var items: [RawItem] = []
        var sawFeedRoot = false
        private var current: RawItem?
        private var field: String?
        private var buffer = ""
        private var depth = 0
        private var fieldDepth = 0
        /// Inside an entry's `author` or `source`, whose `title`/`id`/`name` belong to someone else.
        private var skipDepth: Int?
        /// In-scope `xml:base` values, innermost last; relative links resolve against the innermost.
        private var bases: [(depth: Int, url: URL)] = []

        private func pushBase(_ attributes: [String: String]) {
            guard let value = attributes["xml:base"] ?? attributes["base"],
                let url = URL(string: value, relativeTo: bases.last?.url)?.absoluteURL
            else { return }
            bases.append((depth, url))
        }

        private func resolved(_ link: String) -> String {
            let trimmed = link.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let base = bases.last?.url, let url = URL(string: trimmed, relativeTo: base) else { return link }
            return url.absoluteURL.absoluteString
        }

        func parser(
            _ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
            qualifiedName qName: String?, attributes: [String: String] = [:]
        ) {
            depth += 1
            pushBase(attributes)
            let name = Self.key(elementName, namespace: namespaceURI)
            if depth == 1 {
                sawFeedRoot = ["rss", "feed", "rdf:rdf"].contains(name)
                if !sawFeedRoot { parser.abortParsing() }
                return
            }
            if name == "item" || name == "entry" {
                current = RawItem()
                field = nil
                return
            }
            guard current != nil, field == nil, skipDepth == nil else { return }
            if name == "author" || name == "source" || name == "media:group" {
                skipDepth = depth
                return
            }
            if name == "link", let href = attributes["href"] {
                // Atom: prefer rel="alternate" (or no rel) over enclosures and replies.
                let rel = attributes["rel"]?.lowercased() ?? "alternate"
                if rel == "alternate", current?.link.isEmpty == true { current?.link = resolved(href) }
                return
            }
            if Self.targets[name] != nil {
                field = name
                fieldDepth = depth
                buffer = ""
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            if field != nil { buffer += string }
        }

        func parser(_ parser: XMLParser, foundCDATA block: Data) {
            if field != nil, let text = String(data: block, encoding: .utf8) { buffer += text }
        }

        func parser(
            _ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?
        ) {
            defer {
                if bases.last?.depth == depth { bases.removeLast() }
                depth -= 1
            }
            let name = Self.key(elementName, namespace: namespaceURI)
            if let skip = skipDepth {
                if depth == skip { skipDepth = nil }
                return
            }
            if let open = field, depth == fieldDepth, open == name {
                store(open, buffer)
                field = nil
                buffer = ""
                return
            }
            if name == "item" || name == "entry", let item = current, field == nil {
                items.append(item)
                current = nil
            }
        }

        /// Well-known namespaces by the prefix this parser matches on, whatever prefix the document chose. Atom and
        /// RSS 1.0 elements match by local name; elements of any other namespace are ignored.
        private static let prefixes: [String: String] = [
            "http://purl.org/rss/1.0/modules/content/": "content:", "http://purl.org/dc/elements/1.1/": "dc:",
            "http://www.w3.org/1999/02/22-rdf-syntax-ns#": "rdf:", "http://search.yahoo.com/mrss/": "media:",
        ]
        private static let unprefixed: Set<String> = ["", "http://www.w3.org/2005/Atom", "http://purl.org/rss/1.0/"]

        static func key(_ localName: String, namespace: String?) -> String {
            let local = localName.lowercased()
            let uri = namespace ?? ""
            if unprefixed.contains(uri) { return local }
            return (prefixes[uri] ?? "other:") + local
        }

        /// Which item field each element fills, and whether it replaces an earlier value. Summaries win over full
        /// content, publication dates over update dates, and the first link wins.
        private static let targets: [String: (field: RawField, replaces: Bool)] = [
            "title": (.title, true), "link": (.link, false), "guid": (.guid, true), "id": (.guid, true),
            "description": (.summary, false), "summary": (.summary, false), "content": (.content, false),
            "content:encoded": (.content, false), "pubdate": (.date, true), "published": (.date, true),
            "dc:date": (.date, true), "updated": (.date, false),
        ]

        private func store(_ name: String, _ text: String) {
            guard var item = current, let target = Self.targets[name] else { return }
            let value = target.field == .link ? resolved(text) : text
            if target.replaces || item[target.field].isEmpty { item[target.field] = value }
            current = item
        }
    }
}

/// Markup-free, whitespace-collapsed, bounded text from feed HTML.
public enum FeedText {
    public static func plain(_ html: String, limit: Int) -> String {
        var text = html.replacingOccurrences(of: "<[^>]*>", with: " ", options: .regularExpression)
        text = decodeEntities(text)
        // Entities may decode into tags (`&lt;p&gt;`); feed text is shown as plain text either way.
        text = text.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count > limit else { return text }
        let cut = text.prefix(limit)
        let lastSpace = cut.lastIndex(of: " ") ?? cut.endIndex
        return String(cut[..<lastSpace]).trimmingCharacters(in: .whitespaces) + "…"
    }

    private static let named: [String: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ", "mdash": "—", "ndash": "–",
        "hellip": "…", "rsquo": "’", "lsquo": "‘", "rdquo": "”", "ldquo": "“",
    ]

    static func decodeEntities(_ text: String) -> String {
        guard text.contains("&") else { return text }
        var result = ""
        var index = text.startIndex
        while index < text.endIndex {
            guard text[index] == "&", let semicolon = text[index...].prefix(12).firstIndex(of: ";") else {
                result.append(text[index])
                index = text.index(after: index)
                continue
            }
            let name = String(text[text.index(after: index)..<semicolon])
            if let decoded = decode(name) {
                result += decoded
                index = text.index(after: semicolon)
            } else {
                result.append(text[index])
                index = text.index(after: index)
            }
        }
        return result
    }

    private static func decode(_ name: String) -> String? {
        if let value = named[name.lowercased()] { return value }
        guard name.hasPrefix("#") else { return nil }
        let digits = name.dropFirst()
        let code: UInt32?
        if digits.first == "x" || digits.first == "X" {
            code = UInt32(digits.dropFirst(), radix: 16)
        } else {
            code = UInt32(digits, radix: 10)
        }
        return code.flatMap { Unicode.Scalar($0) }.map { String(Character($0)) }
    }
}

/// RFC 822 (RSS) and ISO 8601 (Atom) dates.
public enum FeedDate {
    private static let rfc822Formats = [
        "EEE, dd MMM yyyy HH:mm:ss zzz", "EEE, dd MMM yyyy HH:mm:ss Z", "EEE, d MMM yyyy HH:mm:ss zzz",
        "EEE, d MMM yyyy HH:mm:ss Z", "dd MMM yyyy HH:mm:ss zzz", "dd MMM yyyy HH:mm:ss Z",
        "EEE, dd MMM yyyy HH:mm zzz", "EEE, dd MMM yyyy HH:mm Z",
    ]

    public static func parse(_ text: String) -> Date? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = iso.date(from: trimmed) { return date }
        iso.formatOptions = [.withInternetDateTime]
        if let date = iso.date(from: trimmed) { return date }
        iso.formatOptions = [.withFullDate]
        if let date = iso.date(from: trimmed) { return date }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        for format in rfc822Formats {
            formatter.dateFormat = format
            if let date = formatter.date(from: trimmed) { return date }
        }
        return nil
    }
}
