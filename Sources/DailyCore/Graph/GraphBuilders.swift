import Foundation

/// Builds the Expertise graph from Atlas memory records: one hub per scope present, every record joined to its
/// scope hub, and records joined to each other when their provenance cites the same file or their content shares
/// salient terms. Deterministic: the same records always give the same graph.
public enum ExpertiseGraphBuilder {
    /// Two records need at least this many shared salient terms to be joined.
    public static let minimumSharedTerms = 2
    /// Each record nominates at most this many of its strongest term edges. Either end can keep an edge.
    public static let maximumTermEdgesPerRecord = 4
    /// Salient terms kept per record.
    public static let termsPerRecord = 8

    public static func hubID(_ scope: String) -> String { "scope:\(scope)" }

    public static func build(_ records: [LuunaMemoryRecord]) -> KnowledgeGraph {
        let scopes = orderedScopes(records.map(\.scope.rawValue))
        var nodes = scopes.map { scope in
            KnowledgeGraph.Node(id: hubID(scope), kind: .hub, label: scope, group: scope)
        }
        var edges: [KnowledgeGraph.Edge] = []
        for record in records {
            nodes.append(
                KnowledgeGraph.Node(
                    id: record.id, kind: .record, label: label(record.content), group: record.scope.rawValue,
                    searchText: record.content + " " + record.provenance))
            edges.append(
                KnowledgeGraph.Edge(
                    from: hubID(record.scope.rawValue), to: record.id, kind: .scope, label: record.scope.rawValue))
        }
        edges += provenanceEdges(records)
        edges += termEdges(records)
        return KnowledgeGraph(nodes: nodes, edges: edges)
    }

    /// project, process, user first (the runtime's scope ladder), then any other scope in first-seen order.
    static func orderedScopes(_ scopes: [String]) -> [String] {
        var seen = Set<String>()
        let unique = scopes.filter { seen.insert($0).inserted }
        let ladder = ["project", "process", "user"]
        return ladder.filter(unique.contains) + unique.filter { !ladder.contains($0) }
    }

    /// The first sentence (or the first 60 characters) of a record, for its node.
    public static func label(_ content: String) -> String {
        let flat = content.split(whereSeparator: \.isNewline).joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
        var sentence = flat
        if let end = flat.firstIndex(where: { ".;:".contains($0) }), flat.distance(from: flat.startIndex, to: end) > 12
        {
            sentence = String(flat[..<end])
        }
        guard sentence.count > 60 else { return sentence }
        let cut = sentence.prefix(57)
        let word = cut.lastIndex(of: " ").map { cut[..<$0] } ?? cut
        return word + "…"
    }

    // MARK: Provenance

    /// File references in a provenance line: slash paths (`crates/a/src/lib.rs`) and bare file names with an
    /// extension (`Cargo.toml`), trailing punctuation trimmed. Identifiers such as `exploration-7000…` are not
    /// paths.
    public static func paths(in provenance: String) -> [String] {
        let separators = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ",;()[]\"'`"))
        var seen = Set<String>()
        return provenance.components(separatedBy: separators).compactMap { raw -> String? in
            let token = raw.trimmingCharacters(in: CharacterSet(charactersIn: ".:"))
            guard token.count >= 3, !token.contains("://") else { return nil }
            let isPath = token.contains("/") && token.split(separator: "/").count >= 2
            let isFile = fileExtension(token) != nil
            guard isPath || isFile, seen.insert(token).inserted else { return nil }
            return token
        }
    }

    private static func fileExtension(_ token: String) -> Substring? {
        guard let dot = token.lastIndex(of: "."), dot != token.startIndex else { return nil }
        let ext = token[token.index(after: dot)...]
        guard (1...5).contains(ext.count), ext.allSatisfy({ $0.isLetter }),
            token[..<dot].contains(where: { $0.isLetter })
        else { return nil }
        return ext
    }

    static func provenanceEdges(_ records: [LuunaMemoryRecord]) -> [KnowledgeGraph.Edge] {
        var byPath: [String: [String]] = [:]
        var order: [String] = []
        for record in records {
            for path in paths(in: record.provenance) {
                if byPath[path] == nil { order.append(path) }
                byPath[path, default: []].append(record.id)
            }
        }
        var shared: [Pair: [String]] = [:]
        var pairs: [Pair] = []
        for path in order {
            let ids = byPath[path] ?? []
            guard ids.count >= 2 else { continue }
            for (index, first) in ids.enumerated() {
                for second in ids[(index + 1)...] where first != second {
                    let pair = Pair(first, second)
                    if shared[pair] == nil { pairs.append(pair) }
                    shared[pair, default: []].append(path)
                }
            }
        }
        return pairs.map { pair in
            let paths = shared[pair] ?? []
            return KnowledgeGraph.Edge(
                from: pair.first, to: pair.second, kind: .provenance, label: paths.joined(separator: ", "),
                weight: Double(paths.count))
        }
    }

    // MARK: Terms

    /// Lowercased words of four or more letters that are not stop words or numbers.
    public static func terms(in text: String) -> [String] {
        text.lowercased()
            .split { !($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "-_")) }
            .filter { $0.count >= 4 && $0.contains(where: \.isLetter) && !stopWords.contains($0) }
    }

    /// The salient terms of each record: terms that appear in at least two records but not in most of them,
    /// ranked by tf-idf, at most `termsPerRecord` each.
    public static func salientTerms(_ records: [LuunaMemoryRecord]) -> [String: [String]] {
        let documents = records.map { (id: $0.id, terms: terms(in: $0.content)) }
        var frequency: [String: Int] = [:]
        for document in documents {
            for term in Set(document.terms) { frequency[term, default: 0] += 1 }
        }
        let count = Double(max(records.count, 1))
        let ceiling = max(2, Int((count * 0.5).rounded(.down)))
        var result: [String: [String]] = [:]
        for document in documents {
            var occurrences: [String: Int] = [:]
            for term in document.terms { occurrences[term, default: 0] += 1 }
            let ranked = occurrences.compactMap { term, tf -> (String, Double)? in
                guard let df = frequency[term], df >= 2, df <= ceiling else { return nil }
                return (term, Double(tf) * log(count / Double(df) + 1))
            }
            .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0 < $1.0 }
            result[document.id] = ranked.prefix(termsPerRecord).map(\.0)
        }
        return result
    }

    static func termEdges(_ records: [LuunaMemoryRecord]) -> [KnowledgeGraph.Edge] {
        let salient = salientTerms(records)
        var candidates: [KnowledgeGraph.Edge] = []
        var candidatesByRecord: [String: [Int]] = [:]
        for (index, first) in records.enumerated() {
            let firstTerms = Set(salient[first.id] ?? [])
            for second in records[(index + 1)...] where second.id != first.id {
                let shared = firstTerms.intersection(salient[second.id] ?? []).sorted()
                guard shared.count >= minimumSharedTerms else { continue }
                let candidate = candidates.count
                candidatesByRecord[first.id, default: []].append(candidate)
                candidatesByRecord[second.id, default: []].append(candidate)
                candidates.append(
                    KnowledgeGraph.Edge(
                        from: first.id, to: second.id, kind: .terms, label: shared.joined(separator: ", "),
                        weight: Double(shared.count)))
            }
        }
        // Each endpoint sorts only its own candidates. Their insertion order breaks exact ties.
        var kept = Set<KnowledgeGraph.Edge>()
        for indices in candidatesByRecord.values {
            let strongest = indices.sorted {
                let lhs = candidates[$0]
                let rhs = candidates[$1]
                return lhs.weight != rhs.weight ? lhs.weight > rhs.weight : lhs.label < rhs.label
            }.prefix(maximumTermEdgesPerRecord)
            kept.formUnion(strongest.lazy.map { candidates[$0] })
        }
        return candidates.filter(kept.contains)
    }

    private struct Pair: Hashable {
        let first: String
        let second: String

        init(_ lhs: String, _ rhs: String) {
            (first, second) = lhs < rhs ? (lhs, rhs) : (rhs, lhs)
        }
    }

    static let stopWords: Set<String> = [
        "about", "above", "after", "again", "against", "also", "and", "another", "any", "are", "because", "been",
        "before", "being", "below", "between", "both", "but", "can", "cannot", "could", "does", "doing", "down",
        "during", "each", "either", "else", "every", "from", "further", "have", "having", "here", "into", "its",
        "itself", "just", "keep", "like", "make", "many", "more", "most", "much", "must", "never", "none", "nor",
        "not", "now", "once", "only", "other", "otherwise", "ours", "over", "own", "same", "should", "since", "some",
        "such", "than", "that", "their", "them", "then", "there", "these", "they", "this", "those", "through", "under",
        "until", "upon", "used", "uses", "using", "very", "via", "was", "were", "what", "when", "where", "whether",
        "which", "while", "will", "with", "within", "without", "would", "your", "yours", "the", "for", "use",
        "needs", "need", "even", "still", "always", "instead", "already", "first", "less", "well", "thus",
    ]
}

/// Builds the Roots graph from accepted intent: one node per intent node, one edge per intent edge with the
/// runtime's relation word. Edges naming a node the view did not include are dropped and counted.
public enum IntentGraphBuilder {
    public struct Result: Equatable, Sendable {
        public let graph: KnowledgeGraph
        /// Edges whose `from` or `to` is not among the nodes.
        public let danglingEdges: Int
    }

    public static func build(_ view: LuunaIntentView) -> Result {
        let nodes = view.nodes.map { node in
            KnowledgeGraph.Node(
                id: node.id, kind: .intent, label: node.slug, group: node.kind.rawValue,
                searchText: [node.status.rawValue, node.author, node.id].joined(separator: " "))
        }
        let ids = Set(view.nodes.map(\.id))
        let edges = view.edges.filter { ids.contains($0.from) && ids.contains($0.to) && $0.from != $0.to }
            .map { KnowledgeGraph.Edge(from: $0.from, to: $0.to, kind: .relation, label: $0.rel.rawValue) }
        return Result(graph: KnowledgeGraph(nodes: nodes, edges: edges), danglingEdges: view.edges.count - edges.count)
    }
}
