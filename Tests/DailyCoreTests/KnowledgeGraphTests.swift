import DailyCore
import XCTest

/// Real-shaped `lu memory`, `lu prompts`, `lu intent-show` and `lu intent-proposals` output, as the live runtime
/// and `packages/api-client/src/index.ts` return them.
enum KnowledgeFixtures {
    static let memory = """
        [{"id":"mem-1","scope":"project",
          "content":"Keep deterministic contracts independent of HTTP and UI. Storage gates authoritative transitions.",
          "provenance":"Luuna exploration exploration-7000, architecture explorer (pattern; files crates/luuna-domain/src/lib.rs, Cargo.toml)",
          "hash":"sha256:72f8","created_at":"2026-12-05T01:30:16.379463+00:00"},
         {"id":"mem-2","scope":"project",
          "content":"Separate Cargo build boundaries: root crates and the desktop workspace. Storage gates are compiled.",
          "provenance":"Luuna exploration exploration-7000, architecture explorer (reference; files Cargo.toml, apps/desktop/package.json)",
          "hash":"sha256:49ac","created_at":"2026-12-05T01:30:17.069125+00:00"},
         {"id":"mem-3","scope":"process",
          "content":"Deterministic contracts and authoritative storage transitions are reviewed before release.",
          "provenance":"Review note (files docs/RELEASING.md)","hash":"sha256:aa01"},
         {"id":"mem-4","scope":"project","content":"Desktop builds use npm for the frontend only.",
          "provenance":"Manual (files apps/desktop/package.json)","hash":"sha256:bb02","extra":{"kept":true}}]
        """

    static let prompts = """
        [{"name":"implement","version":3,"hash":"sha256:0c1d"},{"name":"implement","version":2},
         {"name":"review","version":1,"hash":"sha256:9e8f"}]
        """

    static let intent = """
        {"settings":{"project":"luuna","version":"1","tier":2,"agent_timeout_seconds":120,"proposal_limit":10,
                     "sprout_limit":5,"questions_per_session":3,"proposal_ttl_days":14,"sprout_ttl_days":30,
                     "view_write":false,"flow_heading":true},
         "nodes":[{"id":"n-why","kind":"why","slug":"own-the-day","status":"accepted","author":"brody",
                   "createdAt":"2026-12-01T10:00:00Z"},
                  {"id":"n-goal","kind":"goal","slug":"one-window","status":"accepted","author":"brody",
                   "createdAt":"2026-12-01T10:05:00Z","decidedBy":"brody"},
                  {"id":"n-idea","kind":"idea","slug":"kanban-board","status":"growing","author":"agent",
                   "createdAt":"2026-12-02T09:00:00Z"}],
         "edges":[{"id":"e1","from":"n-goal","to":"n-why","rel":"serves","by":"brody","createdAt":"2026-12-01T10:06:00Z"},
                  {"id":"e2","from":"n-idea","to":"n-goal","rel":"supports","by":"brody","createdAt":"2026-12-02T09:01:00Z"},
                  {"id":"e3","from":"n-idea","to":"n-missing","rel":"supports","by":"agent","createdAt":"2026-12-02T09:02:00Z"}]}
        """

    static let proposals = """
        [{"id":"p-1","kind":"link","from":"n-idea","to":"n-why","rel":"serves","reason":"The board is how the day is owned.",
          "cites":[{"node":"n-why","quote":"own the day"}],"by":"agent","status":"pending","createdAt":"2026-12-03T08:00:00Z"},
         {"id":"p-2","kind":"status","by":"agent","status":"pending","createdAt":"2026-12-03T08:10:00Z","cites":[]}]
        """

    static func decode<Value: Decodable>(_: Value.Type, _ json: String) throws -> Value {
        try JSONDecoder().decode(Value.self, from: Data(json.utf8))
    }
}

final class LuunaKnowledgeModelTests: XCTestCase {
    func testMemoryKeepsNativeFieldsAndScopeVerbatim() throws {
        let records = try KnowledgeFixtures.decode([LuunaMemoryRecord].self, KnowledgeFixtures.memory)
        XCTAssertEqual(records.map(\.id), ["mem-1", "mem-2", "mem-3", "mem-4"])
        XCTAssertEqual(records[2].scope.rawValue, "process")
        XCTAssertNil(records[2].createdAt)
        XCTAssertEqual(records[3].rawFields["extra"]?["kept"], .bool(true))
    }

    func testMemoryWithoutARequiredFieldFailsInsteadOfBecomingEmpty() {
        let missingHash = #"[{"id":"m","scope":"project","content":"x","provenance":"y"}]"#
        XCTAssertThrowsError(try KnowledgeFixtures.decode([LuunaMemoryRecord].self, missingHash))
    }

    func testPromptsAreIdentifiedByNameAndVersion() throws {
        let prompts = try KnowledgeFixtures.decode([LuunaPromptRecord].self, KnowledgeFixtures.prompts)
        XCTAssertEqual(prompts.map(\.id), ["implement@3", "implement@2", "review@1"])
        XCTAssertNil(prompts[1].hash)
    }

    func testIntentViewAndProposalsDecode() throws {
        let view = try KnowledgeFixtures.decode(LuunaIntentView.self, KnowledgeFixtures.intent)
        XCTAssertEqual(view.nodes.map(\.slug), ["own-the-day", "one-window", "kanban-board"])
        XCTAssertEqual(view.nodes[1].decidedBy, "brody")
        XCTAssertEqual(view.edges.map(\.rel.rawValue), ["serves", "supports", "supports"])
        XCTAssertEqual(view.settings["tier"], .number(2))
        let proposals = try KnowledgeFixtures.decode([LuunaIntentProposal].self, KnowledgeFixtures.proposals)
        XCTAssertEqual(proposals[0].cites, [LuunaIntentProposal.Cite(node: "n-why", quote: "own the day")])
        XCTAssertEqual(proposals[1].cites, [])
        XCTAssertNil(proposals[1].from)
    }

    func testEmptyIntentFromTheLiveRuntimeDecodes() throws {
        let live = """
            {"settings":{"project":"luuna","version":"1","tier":2,"agent_timeout_seconds":120,"proposal_limit":10,
            "sprout_limit":5,"questions_per_session":3,"proposal_ttl_days":14,"sprout_ttl_days":30,"view_write":false,
            "flow_heading":true},"nodes":[],"edges":[]}
            """
        let view = try KnowledgeFixtures.decode(LuunaIntentView.self, live)
        XCTAssertTrue(view.nodes.isEmpty)
        XCTAssertTrue(IntentGraphBuilder.build(view).graph.isEmpty)
    }

    func testTicketPriorityAndLabelsOnlyWhenNative() throws {
        let json = """
            [{"id":"t1","project_id":"p","revision":1,"title":"A","priority":2,"labels":["ui","board"]},
             {"id":"t2","project_id":"p","revision":1,"title":"B"}]
            """
        let tickets = try KnowledgeFixtures.decode([LuunaTicketRecord].self, json)
        XCTAssertEqual(tickets[0].nativePriority, "2")
        XCTAssertEqual(tickets[0].nativeLabels, ["ui", "board"])
        XCTAssertNil(tickets[1].nativePriority)
        XCTAssertEqual(tickets[1].nativeLabels, [])
    }
}

final class KnowledgeGraphTests: XCTestCase {
    private func records() throws -> [LuunaMemoryRecord] {
        try KnowledgeFixtures.decode([LuunaMemoryRecord].self, KnowledgeFixtures.memory)
    }

    func testExpertiseGraphHasAHubPerScopePresentAndJoinsEveryRecordToItsScope() throws {
        let graph = ExpertiseGraphBuilder.build(try records())
        XCTAssertEqual(graph.nodes.filter { $0.kind == .hub }.map(\.label), ["project", "process"])
        let scopeEdges = graph.edges.filter { $0.kind == .scope }
        XCTAssertEqual(scopeEdges.count, 4)
        XCTAssertTrue(scopeEdges.contains { $0.from == "scope:process" && $0.to == "mem-3" })
    }

    func testProvenancePathsAreExtractedWithoutIdentifiers() {
        let paths = ExpertiseGraphBuilder.paths(
            in: "Luuna exploration exploration-7000, explorer (pattern; files crates/a/src/lib.rs, Cargo.toml).")
        XCTAssertEqual(paths, ["crates/a/src/lib.rs", "Cargo.toml"])
        XCTAssertEqual(ExpertiseGraphBuilder.paths(in: "see https://example.com/x and v1.2"), [])
    }

    func testSharedProvenanceFilesJoinRecords() throws {
        let graph = ExpertiseGraphBuilder.build(try records())
        let provenance = graph.edges.filter { $0.kind == .provenance }
        XCTAssertTrue(provenance.contains { Set([$0.from, $0.to]) == ["mem-1", "mem-2"] && $0.label == "Cargo.toml" })
        XCTAssertTrue(
            provenance.contains {
                Set([$0.from, $0.to]) == ["mem-2", "mem-4"] && $0.label == "apps/desktop/package.json"
            })
    }

    func testSharedSalientTermsJoinRecords() throws {
        let graph = ExpertiseGraphBuilder.build(try records())
        let terms = graph.edges.filter { $0.kind == .terms }
        let joined = terms.first { Set([$0.from, $0.to]) == ["mem-1", "mem-3"] }
        XCTAssertNotNil(joined)
        XCTAssertGreaterThanOrEqual(joined?.weight ?? 0, Double(ExpertiseGraphBuilder.minimumSharedTerms))
        XCTAssertTrue(joined?.label.contains("deterministic") ?? false)
    }

    func testTermEdgeCapKeepsTheStrongestFromEitherEndInCandidateOrder() throws {
        let linked = ["z", "a", "q", "b", "m", "c", "p", "d"]
        let documents: [[String: String]] = (0..<16).map { index in
            let id = index < linked.count ? linked[index] : "isolated-\(index)"
            let content: String
            switch index {
            case 5, 6: content = "graph storage revision"
            case 0..<linked.count: content = "graph storage"
            default: content = "isolated-\(index)"
            }
            return ["id": id, "scope": "project", "content": content, "provenance": "fixture", "hash": id]
        }
        let records = try JSONDecoder().decode([LuunaMemoryRecord].self, from: JSONEncoder().encode(documents))
        let edges = ExpertiseGraphBuilder.build(records).edges.filter { $0.kind == .terms }

        XCTAssertEqual(
            edges.map { "\($0.from)-\($0.to)" },
            [
                "z-a", "z-q", "z-b", "z-m", "z-c", "z-p", "z-d",
                "a-q", "a-b", "a-m", "a-c", "a-p", "a-d",
                "q-b", "q-m", "q-c", "q-p", "q-d",
                "b-m", "b-d", "c-p",
            ])
        XCTAssertEqual(edges.last?.weight, 3)
    }

    func testTermsSkipStopWordsAndShortWords() {
        XCTAssertEqual(
            ExpertiseGraphBuilder.terms(in: "Keep the storage and THE gates, with 2026 tests"),
            ["storage", "gates", "tests"])
    }

    func testTheGraphIsDeterministic() throws {
        XCTAssertEqual(ExpertiseGraphBuilder.build(try records()), ExpertiseGraphBuilder.build(try records()))
    }

    func testIntentGraphDropsDanglingEdgesAndKeepsRelationWords() throws {
        let view = try KnowledgeFixtures.decode(LuunaIntentView.self, KnowledgeFixtures.intent)
        let result = IntentGraphBuilder.build(view)
        XCTAssertEqual(result.danglingEdges, 1)
        XCTAssertEqual(result.graph.edges.map(\.label), ["serves", "supports"])
        XCTAssertEqual(result.graph.node("n-goal")?.group, "goal")
    }

    func testSearchShowsHitsWithTheirNeighbours() throws {
        let graph = ExpertiseGraphBuilder.build(try records())
        XCTAssertNil(graph.matching("  "))
        let shown = try XCTUnwrap(graph.matching("npm frontend"))
        XCTAssertTrue(shown.contains("mem-4"))
        XCTAssertTrue(shown.contains("scope:project"))
        XCTAssertEqual(graph.hits("npm frontend"), ["mem-4"])
    }

    /// 200 records citing one file: the shape that made every redraw rescan the edges once per hit.
    func testSearchFindsHitsOnceAndTheirNeighboursInOnePass() {
        let ids = (0..<200).map { "rec-\($0)" }
        let nodes =
            [KnowledgeGraph.Node(id: "file", kind: .hub, label: "Shared file", group: "project")]
            + ids.map { .init(id: $0, kind: .record, label: $0, group: "project", searchText: "cites shared.swift") }
            + [.init(id: "lone", kind: .record, label: "Lone", group: "process")]
        let edges =
            ids.map { KnowledgeGraph.Edge(from: "file", to: $0, kind: .provenance, label: "shared.swift") }
            + [.init(from: "rec-0", to: "lone", kind: .terms, label: "lone")]
        let graph = KnowledgeGraph(nodes: nodes, edges: edges)

        let one = graph.search("REC-0  cites")
        XCTAssertEqual(one.hits, ["rec-0"])
        XCTAssertEqual(one.shown, ["rec-0", "file", "lone"])
        XCTAssertEqual(graph.hits("REC-0  cites"), one.hits)
        XCTAssertEqual(graph.matching("REC-0  cites"), one.shown)

        let all = graph.search("shäred")
        XCTAssertEqual(all.hits, Set(ids + ["file"]), "Case and diacritics are ignored")
        XCTAssertEqual(all.shown, Set(nodes.map(\.id)))

        XCTAssertEqual(graph.search(" \n ").hits, [])
        XCTAssertNil(graph.search(" \n ").shown, "An empty query shows everything")
    }

    func testTheSearchCacheSearchesAgainOnlyWhenTheGraphOrQueryChanges() {
        let cache = KnowledgeGraphSearchCache()
        let graph = KnowledgeGraph(nodes: [.init(id: "a", kind: .record, label: "alpha", group: "g")], edges: [])
        XCTAssertEqual(cache.search("alpha", in: graph).hits, ["a"])
        XCTAssertEqual(cache.search("alpha", in: graph), graph.search("alpha"))
        XCTAssertEqual(cache.search("beta", in: graph).hits, [])

        let renamed = KnowledgeGraph(nodes: [.init(id: "a", kind: .record, label: "beta", group: "g")], edges: [])
        XCTAssertEqual(cache.search("beta", in: renamed).hits, ["a"], "Same ids, new text: searched again")
    }

    func testEdgesNamingUnknownNodesOrSelfLoopsAreDropped() {
        let graph = KnowledgeGraph(
            nodes: [.init(id: "a", kind: .record, label: "a", group: "g")],
            edges: [
                .init(from: "a", to: "a", kind: .terms, label: ""), .init(from: "a", to: "b", kind: .terms, label: ""),
            ]
        )
        XCTAssertTrue(graph.edges.isEmpty)
    }
}

final class ForceLayoutTests: XCTestCase {
    private func graph() throws -> KnowledgeGraph {
        ExpertiseGraphBuilder.build(try KnowledgeFixtures.decode([LuunaMemoryRecord].self, KnowledgeFixtures.memory))
    }

    func testTheSameGraphLaysOutTheSameWay() throws {
        var first = ForceLayout(graph: try graph())
        var second = ForceLayout(graph: try graph())
        first.settle()
        second.settle()
        XCTAssertEqual(first.positions, second.positions)
    }

    @MainActor
    func testSettlingOffTheMainActorMatchesSettlingInPlace() async throws {
        let graph = try graph()
        var inPlace = ForceLayout(graph: graph)
        inPlace.settle(maximumSteps: 160)
        let settled = await ForceLayout.settled(graph, maximumSteps: 160)
        XCTAssertEqual(settled?.positions, inPlace.positions)
    }

    func testACancelledSettleIsDropped() async throws {
        let graph = try graph()
        let task = Task { () -> ForceLayout? in
            withUnsafeCurrentTask { $0?.cancel() }
            return await ForceLayout.settled(graph, maximumSteps: 10)
        }
        let result = await task.value
        XCTAssertNil(result)
    }

    func testTheLayoutComesToRest() throws {
        var layout = ForceLayout(graph: try graph())
        let steps = layout.settle(maximumSteps: 2000)
        XCTAssertLessThan(steps, 2000)
        XCTAssertTrue(layout.isSettled)
        XCTAssertLessThan(layout.step(), 1)
    }

    func testJoinedNodesEndCloserThanDistantOnes() {
        // A path a–b–c–d–e: neighbours rest near the spring length, the ends far apart.
        let ids = ["a", "b", "c", "d", "e"]
        let nodes = ids.map { KnowledgeGraph.Node(id: $0, kind: .record, label: $0, group: "g") }
        let edges = zip(ids, ids.dropFirst()).map { KnowledgeGraph.Edge(from: $0, to: $1, kind: .terms, label: "") }
        var layout = ForceLayout(graph: KnowledgeGraph(nodes: nodes, edges: edges))
        layout.settle(maximumSteps: 3000)
        let distance = { (lhs: String, rhs: String) in layout.positions[lhs]!.distance(to: layout.positions[rhs]!) }
        XCTAssertLessThan(distance("a", "b"), distance("a", "e"))
        XCTAssertLessThan(distance("c", "d"), distance("a", "e"))
    }

    func testAPinnedNodeStaysWhereItWasDropped() throws {
        var layout = ForceLayout(graph: try graph())
        let spot = GraphPoint(x: 500, y: -300)
        layout.pin("mem-1", at: spot)
        for _ in 0..<50 { layout.step() }
        XCTAssertEqual(layout.positions["mem-1"], spot)
        layout.unpin("mem-1")
        layout.step()
        XCTAssertNotEqual(layout.positions["mem-1"], spot)
    }

    func testCoincidentNodesSeparate() {
        let nodes = ["a", "b"].map { KnowledgeGraph.Node(id: $0, kind: .record, label: $0, group: "g") }
        let seed = ["a": GraphPoint.zero, "b": GraphPoint.zero]
        var layout = ForceLayout(graph: KnowledgeGraph(nodes: nodes, edges: []), seed: seed)
        layout.step()
        XCTAssertGreaterThan(layout.positions["a"]!.distance(to: layout.positions["b"]!), 0)
    }

    func testHitTestingFindsTheNearestNode() {
        let nodes = ["a", "b"].map { KnowledgeGraph.Node(id: $0, kind: .record, label: $0, group: "g") }
        let seed = ["a": GraphPoint(x: 0, y: 0), "b": GraphPoint(x: 100, y: 0)]
        let layout = ForceLayout(graph: KnowledgeGraph(nodes: nodes, edges: []), seed: seed)
        XCTAssertEqual(layout.node(near: GraphPoint(x: 90, y: 4), within: 20), "b")
        XCTAssertNil(layout.node(near: GraphPoint(x: 50, y: 0), within: 20))
    }

    func testStableHashDoesNotDependOnTheProcess() {
        XCTAssertEqual(ForceLayout.stableHash("a"), 0xaf63_dc4c_8601_ec8c)
    }
}
