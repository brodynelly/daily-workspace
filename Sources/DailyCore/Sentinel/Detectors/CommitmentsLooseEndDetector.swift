import Foundation

/// `commitments.loose-end`: a promise phrase ("I'll send", "follow up", "get back to", "remind me", "need to") in a
/// daily note 2 or more days old (multiplied by the tuning factor) whose key words appear in no later daily note.
/// Checkbox lines are skipped (old checkboxes are never tasks), and titles say "possible loose end", never "task".
/// One candidate per note, so a dismissed note comes back only when its promises change.
public struct CommitmentsLooseEndDetector: SentinelDetector {
    public let id = "commitments.loose-end"
    public let area = SentinelArea.commitments

    static let phrases = ["i'll send", "follow up", "get back to", "remind me", "need to"]
    static let stopWords: Set<String> = [
        "about", "after", "again", "also", "back", "before", "could", "from", "have", "into", "just", "maybe",
        "more", "next", "really", "should", "some", "that", "their", "them", "then", "there", "they", "this",
        "those", "today", "tomorrow", "week", "what", "when", "will", "with", "would", "your",
    ]

    public init() {}

    public func detect(_ snapshot: SentinelSnapshot, tuning: SentinelTuning) -> [SentinelCandidate] {
        let minimumAge = 2 * tuning.factor(for: id)
        return snapshot.recentDailyNotes.compactMap { note in
            guard Double(snapshot.calendarDays(since: note.date)) >= minimumAge else { return nil }
            let noteDay = snapshot.calendar.startOfDay(for: note.date)
            let later = snapshot.recentDailyNotes
                .filter { snapshot.calendar.startOfDay(for: $0.date) > noteDay }
                .map { Self.normalized($0.text) }
            let loose = Self.promises(in: note.text).filter { promise in
                !later.contains { Self.mentions(promise.keyWords, in: $0) }
            }
            guard let first = loose.first else { return nil }
            let more = loose.count > 1 ? " and \(loose.count - 1) more" : ""
            return SentinelCandidate(
                detector: id, area: area,
                title: "Possible loose end in \(note.path): “\(SentinelWording.snippet(first.line))”\(more)",
                evidence: [SentinelEvidence(kind: .notePath, id: note.path)], severity: .medium,
                stateKey: SentinelCandidate.hash(loose.map(\.line)))
        }
    }

    struct Promise: Equatable {
        /// The line, trimmed and without its list marker.
        var line: String
        /// Up to four distinctive words after the phrase, lowercased.
        var keyWords: [String]
    }

    /// Lines holding a promise phrase and at least one key word after it.
    static func promises(in text: String) -> [Promise] {
        text.components(separatedBy: .newlines).compactMap { raw in
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !isCheckbox(line) else { return nil }
            let lowered = normalized(line)
            let ranges = phrases.compactMap { lowered.range(of: $0) }
            guard let range = ranges.min(by: { $0.lowerBound < $1.lowerBound }) else { return nil }
            let keyWords = Self.keyWords(in: String(lowered[range.upperBound...]))
            guard !keyWords.isEmpty else { return nil }
            return Promise(line: stripMarker(line), keyWords: keyWords)
        }
    }

    /// A later note mentions a promise when it holds two of its key words, or its only one.
    static func mentions(_ keyWords: [String], in normalizedText: String) -> Bool {
        let found = keyWords.filter { normalizedText.contains($0) }.count
        return found >= min(2, keyWords.count)
    }

    static func keyWords(in text: String) -> [String] {
        var words: [String] = []
        for word in text.components(separatedBy: CharacterSet.alphanumerics.inverted)
        where word.count >= 4 && !stopWords.contains(word) && !words.contains(word) {
            words.append(word)
            if words.count == 4 { break }
        }
        return words
    }

    /// Lowercased, with typographic apostrophes made straight so "I’ll" matches "i'll".
    static func normalized(_ text: String) -> String {
        text.lowercased().replacingOccurrences(of: "\u{2019}", with: "'")
    }

    /// `- [ ] …`, `* [x] …` or `1. [ ] …`.
    static func isCheckbox(_ line: String) -> Bool {
        let body = stripMarker(line)
        return body != line && (body.hasPrefix("[ ]") || body.lowercased().hasPrefix("[x]"))
    }

    /// `line` without a leading `-`, `*`, `+` or `1.` list marker.
    static func stripMarker(_ line: String) -> String {
        for marker in ["- ", "* ", "+ "] where line.hasPrefix(marker) {
            return String(line.dropFirst(marker.count)).trimmingCharacters(in: .whitespaces)
        }
        let digits = line.prefix { $0.isNumber }
        if !digits.isEmpty, line.dropFirst(digits.count).hasPrefix(". ") {
            return String(line.dropFirst(digits.count + 2)).trimmingCharacters(in: .whitespaces)
        }
        return line
    }
}
