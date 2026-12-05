import Foundation

/// A small undirected graph for the Projects screen's Expertise and Roots views: nodes with a kind and a group
/// (the runtime's scope or node kind, verbatim), and edges that say why two nodes are joined. Built from native
/// records by `ExpertiseGraphBuilder` and `IntentGraphBuilder`; laid out by `ForceLayout`. Presentation only: an
/// edge never states a status, an owner or a decision.
public struct KnowledgeGraph: Equatable, Sendable {
    public enum NodeKind: String, Equatable, Sendable {
        /// A scope hub (Atlas `project`, `process`, `user`).
        case hub
        /// An Atlas memory record.
        case record
        /// An accepted intent node.
        case intent
    }

    public struct Node: Equatable, Sendable, Identifiable {
        public let id: String
        public let kind: NodeKind
        /// The short text drawn beside the node.
        public let label: String
        /// The native word the node is grouped and coloured by (a memory scope or an intent kind).
        public let group: String
        /// Text the search filter matches besides the label (a record's content and provenance).
        public let searchText: String

        public init(id: String, kind: NodeKind, label: String, group: String, searchText: String = "") {
            self.id = id
            self.kind = kind
            self.label = label
            self.group = group
            self.searchText = searchText
        }
    }

    public enum EdgeKind: String, Equatable, Sendable, CaseIterable {
        /// A record belongs to its scope hub.
        case scope
        /// Two records cite the same file in their provenance.
        case provenance
        /// Two records share salient terms.
        case terms
        /// An accepted intent relation; the label is the runtime's `rel`.
        case relation
    }

    public struct Edge: Equatable, Sendable, Hashable {
        public let from: String
        public let to: String
        public let kind: EdgeKind
        /// Why the edge exists: the shared paths or terms, or the relation word.
        public let label: String
        /// Spring strength multiplier, at least 1.
        public let weight: Double

        public init(from: String, to: String, kind: EdgeKind, label: String, weight: Double = 1) {
            self.from = from
            self.to = to
            self.kind = kind
            self.label = label
            self.weight = max(1, weight)
        }

        public func touches(_ id: String) -> Bool { from == id || to == id }

        public func other(than id: String) -> String? {
            if from == id { return to }
            if to == id { return from }
            return nil
        }
    }

    public let nodes: [Node]
    public let edges: [Edge]

    public init(nodes: [Node], edges: [Edge]) {
        var seen = Set<String>()
        self.nodes = nodes.filter { seen.insert($0.id).inserted }
        // An edge must join two distinct nodes of this graph.
        self.edges = edges.filter { $0.from != $0.to && seen.contains($0.from) && seen.contains($0.to) }
    }

    public var isEmpty: Bool { nodes.isEmpty }

    public func node(_ id: String) -> Node? { nodes.first { $0.id == id } }

    /// The ids joined to `id` by any edge.
    public func neighbours(of id: String) -> Set<String> {
        Set(edges.compactMap { $0.other(than: id) })
    }

    /// The edges that touch `id`, strongest first.
    public func edges(touching id: String) -> [Edge] {
        edges.filter { $0.touches(id) }.sorted { lhs, rhs in
            lhs.weight != rhs.weight ? lhs.weight > rhs.weight : lhs.label < rhs.label
        }
    }

    /// A search's result: the direct hits and the nodes it shows.
    public struct Search: Equatable, Sendable {
        /// The nodes whose label, group or search text contains every word of the query, for highlighting.
        public let hits: Set<String>
        /// The hits plus their neighbours, so each match keeps its context; nil for an empty query, which shows
        /// everything.
        public let shown: Set<String>?
    }

    /// Searches once: the direct hits of `query` (case and diacritics ignored), then their neighbours in a single
    /// pass over the edges.
    public func search(_ query: String) -> Search {
        let words = query.split(whereSeparator: \.isWhitespace).map { Self.folded(String($0)) }
        guard !words.isEmpty else { return Search(hits: [], shown: nil) }
        var hits = Set<String>()
        for node in nodes {
            let haystack = Self.folded(node.label + " " + node.group + " " + node.searchText)
            if words.allSatisfy({ haystack.contains($0) }) { hits.insert(node.id) }
        }
        var shown = hits
        for edge in edges {
            if hits.contains(edge.from) { shown.insert(edge.to) }
            if hits.contains(edge.to) { shown.insert(edge.from) }
        }
        return Search(hits: hits, shown: shown)
    }

    /// The nodes a search shows (`Search.shown`).
    public func matching(_ query: String) -> Set<String>? { search(query).shown }

    /// The direct hits of `query` (`Search.hits`).
    public func hits(_ query: String) -> Set<String> { search(query).hits }

    private static func folded(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }
}

/// The last `KnowledgeGraph.search`, reused while the graph and query are unchanged: a canvas redraws many times a
/// second while its layout glides, and a search scans every node and edge.
public final class KnowledgeGraphSearchCache {
    private struct Entry {
        let graph: KnowledgeGraph
        let query: String
        let result: KnowledgeGraph.Search
    }

    private var last: Entry?

    public init() {}

    public func search(_ query: String, in graph: KnowledgeGraph) -> KnowledgeGraph.Search {
        if let last, last.query == query, last.graph == graph { return last.result }
        let result = graph.search(query)
        last = Entry(graph: graph, query: query, result: result)
        return result
    }
}
