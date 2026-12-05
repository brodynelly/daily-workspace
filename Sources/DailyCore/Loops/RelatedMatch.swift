import Foundation

/// Lexical "related" matching for a local task: which notes, tickets and events share its words. A match is a hint
/// to look, never a status, an owner or a link: it says only which words two texts have in common.
public enum RelatedMatch {
    /// One candidate that shares words with the task, and the words it shares (in the task's order).
    public struct Hit<Value> {
        public let value: Value
        public let shared: [String]
        /// Shared words found in the candidate's title (path or name), which rank first.
        public let inTitle: Int
    }

    /// The task's distinct searchable words: lowercased, at least four characters, not common English words.
    public static func terms(_ text: String) -> [String] {
        var seen = Set<String>()
        return ExpertiseGraphBuilder.terms(in: text).filter { seen.insert($0).inserted }
    }

    /// How many of `terms` a candidate must share: every term for a one- or two-word task, two otherwise, so one
    /// common word in a long title is never enough.
    public static func required(for terms: [String]) -> Int { min(terms.count, 2) }

    /// Candidates sharing at least `required(for:)` of `terms`, most shared first, then most in the title, then
    /// in their given order. At most `limit`.
    public static func rank<Value>(
        _ candidates: [Value], terms: [String], title: (Value) -> String, body: (Value) -> String = { _ in "" },
        limit: Int = 8
    ) -> [Hit<Value>] {
        let needed = required(for: terms)
        guard needed > 0 else { return [] }
        let hits = candidates.enumerated().compactMap { index, candidate -> (Int, Hit<Value>)? in
            let titleWords = Set(ExpertiseGraphBuilder.terms(in: title(candidate)))
            let bodyText = body(candidate)
            let bodyWords = bodyText.isEmpty ? [] : Set(ExpertiseGraphBuilder.terms(in: bodyText))
            let shared = terms.filter { titleWords.contains($0) || bodyWords.contains($0) }
            guard shared.count >= needed else { return nil }
            let inTitle = shared.filter(titleWords.contains).count
            return (index, Hit(value: candidate, shared: shared, inTitle: inTitle))
        }
        return
            hits
            .sorted { lhs, rhs in
                if lhs.1.shared.count != rhs.1.shared.count { return lhs.1.shared.count > rhs.1.shared.count }
                if lhs.1.inTitle != rhs.1.inTitle { return lhs.1.inTitle > rhs.1.inTitle }
                return lhs.0 < rhs.0
            }
            .prefix(limit)
            .map(\.1)
    }
}
