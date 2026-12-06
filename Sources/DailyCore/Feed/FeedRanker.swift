import Foundation

/// A feed entry with why it is where it is: its score and the interests it matched.
public struct RankedFeedEntry: Equatable, Sendable, Identifiable {
    public var id: String { entry.id }
    public let entry: FeedEntry
    public let kind: FeedSource.Kind
    public let score: Double
    /// Interests found in the title or summary, in the order they were configured.
    public let matches: [String]

    public init(entry: FeedEntry, kind: FeedSource.Kind, score: Double, matches: [String]) {
        self.entry = entry
        self.kind = kind
        self.score = score
        self.matches = matches
    }
}

/// Orders entries for one person: interest matches (title counts three times the summary), then recency with a
/// half-life (news fades in about a day and a half, lessons over two weeks), scaled by the source's weight.
/// Deterministic for a given `now`, and duplicates of one story across feeds collapse to the best-scored copy.
public struct FeedRanker: Sendable {
    public let interests: [String]
    public var now: Date
    public var newsHalfLife: TimeInterval = 36 * 3_600
    public var lessonHalfLife: TimeInterval = 14 * 86_400

    public init(interests: [String], now: Date) {
        self.interests = FeedInterests.normalized(interests)
        self.now = now
    }

    public func rank(_ entries: [FeedEntry], sources: [FeedSource], maxAge: TimeInterval? = nil) -> [RankedFeedEntry] {
        let byID = Dictionary(sources.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var best: [String: RankedFeedEntry] = [:]
        for entry in entries {
            guard let source = byID[entry.sourceID] else { continue }
            if let maxAge, let published = entry.published, now.timeIntervalSince(published) > maxAge { continue }
            let ranked = score(entry, source: source)
            let key = Self.storyKey(entry)
            if let existing = best[key], existing.score >= ranked.score { continue }
            best[key] = ranked
        }
        return best.values.sorted { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            let left = lhs.entry.published ?? .distantPast
            let right = rhs.entry.published ?? .distantPast
            if left != right { return left > right }
            return lhs.id < rhs.id
        }
    }

    public func score(_ entry: FeedEntry, source: FeedSource) -> RankedFeedEntry {
        let title = FeedInterests.searchable(entry.title)
        let summary = FeedInterests.searchable(entry.summary)
        var matches: [String] = []
        var relevance = 1.0
        for interest in interests {
            let needle = " \(interest) "
            let inTitle = title.contains(needle)
            let inSummary = summary.contains(needle)
            guard inTitle || inSummary else { continue }
            matches.append(interest)
            relevance += inTitle ? 3 : 1
        }
        let halfLife = source.kind == .lesson ? lessonHalfLife : newsHalfLife
        let freshness: Double
        if let published = entry.published {
            let age = max(0, now.timeIntervalSince(published))
            freshness = pow(0.5, age / halfLife)
        } else {
            freshness = 0.25
        }
        return RankedFeedEntry(
            entry: entry, kind: source.kind, score: relevance * freshness * source.weight, matches: matches)
    }

    /// The same story syndicated by two feeds shares a link (without tracking parameters) or, failing that, a
    /// title. Other query items are kept: `watch?v=abc` and `watch?v=xyz` are different stories.
    static func storyKey(_ entry: FeedEntry) -> String {
        if let link = entry.link, let parts = URLComponents(url: link, resolvingAgainstBaseURL: false) {
            var host = (parts.host ?? "").lowercased()
            if host.hasPrefix("www.") { host.removeFirst(4) }
            let defaultPort = parts.scheme?.lowercased() == "https" ? 443 : 80
            if let port = parts.port, port != defaultPort { host += ":\(port)" }
            let encodedPath = normalizeEscapes(parts.percentEncodedPath)
            let path = encodedPath.hasSuffix("/") ? String(encodedPath.dropLast()) : encodedPath
            // Sort by normalized name, keeping relative order among repeated names. Reserved escapes stay encoded.
            let items = (parts.percentEncodedQueryItems ?? [])
                .map { URLQueryItem(name: normalizeEscapes($0.name), value: $0.value.map(normalizeEscapes)) }
                .filter { !isTracking($0.name) }
                .sorted { $0.name < $1.name }
            var query = URLComponents()
            query.percentEncodedQueryItems = items.isEmpty ? nil : items
            return "link:\(host)\(path)" + (query.percentEncodedQuery.map { "?\($0)" } ?? "")
        }
        return "title:" + FeedInterests.searchable(entry.title)
    }

    /// URI unreserved characters are equivalent to their escapes. Keep reserved characters encoded and unify
    /// escape case, so `%2f` and `%2F` match each other but stay distinct from a path separator.
    private static func normalizeEscapes(_ component: String) -> String {
        guard component.utf8.contains(UInt8(ascii: "%")) else { return component }
        let bytes = Array(component.utf8)
        let hex = Array("0123456789ABCDEF".utf8)
        var normalized: [UInt8] = []
        normalized.reserveCapacity(bytes.count)
        var index = 0
        while index < bytes.count {
            if bytes[index] == UInt8(ascii: "%"), index + 2 < bytes.count,
                // swiftlint:disable:next optional_data_string_conversion
                let value = UInt8(String(decoding: bytes[(index + 1)...(index + 2)], as: UTF8.self), radix: 16)
            {
                if unreserved.contains(value) {
                    normalized.append(value)
                } else {
                    normalized += [UInt8(ascii: "%"), hex[Int(value >> 4)], hex[Int(value & 0x0f)]]
                }
                index += 3
            } else {
                normalized.append(bytes[index])
                index += 1
            }
        }
        // `component`'s own bytes with escapes rewritten as ASCII, so this is valid UTF-8 and decodes losslessly.
        // swiftlint:disable:next optional_data_string_conversion
        return String(decoding: normalized, as: UTF8.self)
    }

    private static let unreserved = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~".utf8)

    private static let trackingNames: Set<String> = [
        "ref", "source", "fbclid", "gclid", "mc_cid", "mc_eid", "igshid", "si", "cmpid",
    ]

    static func isTracking(_ name: String) -> Bool {
        let lowered = name.lowercased()
        return lowered.hasPrefix("utm_") || trackingNames.contains(lowered)
    }
}

/// The topics a person's feed is ranked by: configured interests plus their project hubs' titles and tags.
public enum FeedInterests {
    /// Combine configured interests with project names and tags; lowercased, de-duplicated, at most `limit`.
    /// Single-word project names shorter than three letters are dropped (`ai` would match too much as a hub name,
    /// so it only counts when configured).
    public static func terms(
        configured: [String], projectTitles: [String], projectTags: [String], limit: Int = 48
    ) -> [String] {
        var projectTerms: [String] = []
        for title in projectTitles {
            let term = normalizedTerm(title)
            if term.count >= 3 { projectTerms.append(term) }
        }
        for tag in projectTags {
            let leaf = tag.split(separator: "/").last.map(String.init) ?? tag
            let term = normalizedTerm(leaf.replacingOccurrences(of: "#", with: ""))
            if term.count >= 3, !generic.contains(term) { projectTerms.append(term) }
        }
        return Array(normalized(configured + projectTerms).prefix(limit))
    }

    /// Lowercased, punctuation-free, de-duplicated, keeping the first occurrence's order.
    public static func normalized(_ terms: [String]) -> [String] {
        var seen = Set<String>()
        return terms.map(normalizedTerm).filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    /// Text as space-padded lowercase words, so `" swift "` matches the word and not `swiftly`.
    public static func searchable(_ text: String) -> String {
        " \(normalizedTerm(text)) "
    }

    static func normalizedTerm(_ text: String) -> String {
        let lowered = text.lowercased()
        var words: [String] = []
        var word = ""
        for character in lowered {
            if character.isLetter || character.isNumber {
                word.append(character)
            } else if !word.isEmpty {
                words.append(word)
                word = ""
            }
        }
        if !word.isEmpty { words.append(word) }
        return words.joined(separator: " ")
    }

    /// Tags that describe a note's kind rather than a topic.
    private static let generic: Set<String> = ["project", "projects", "hub", "active", "archive", "notes", "todo"]
}

/// A project hub's last sign of life, for the Feed page's "pick up where you left off" items.
public struct ProjectActivity: Equatable, Sendable {
    public var slug: String
    public var title: String
    public var path: String
    public var lastActivity: Date?

    public init(slug: String, title: String, path: String, lastActivity: Date?) {
        self.slug = slug
        self.title = title
        self.path = path
        self.lastActivity = lastActivity
    }

    /// Projects untouched for at least `idleDays` but not abandoned (within `staleAfterDays`), most recently active
    /// first, at most `limit`. A project without any dated activity is not suggested: its age is unknown.
    public static func resumable(
        _ projects: [ProjectActivity], now: Date, idleDays: Int = 5, staleAfterDays: Int = 45, limit: Int = 3
    ) -> [ProjectActivity] {
        let day: TimeInterval = 86_400
        let idle = projects.filter { project in
            guard let last = project.lastActivity else { return false }
            let age = now.timeIntervalSince(last)
            return age >= Double(idleDays) * day && age <= Double(staleAfterDays) * day
        }
        let recentFirst = idle.sorted { ($0.lastActivity ?? .distantPast) > ($1.lastActivity ?? .distantPast) }
        return Array(recentFirst.prefix(limit))
    }
}
