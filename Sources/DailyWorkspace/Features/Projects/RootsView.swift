import DailyCore
import SwiftUI

/// Projects › Roots: the project's accepted intent (`lu intent-show <project> --json`) as Playroom cards grouped by
/// kind (the default) or a graph of its nodes and relations, its pending proposals (`lu intent-proposals <project> --json`) with what each cites, and the intent
/// settings under Details. Only a person accepts a proposal, in Luuna; nothing is accepted or rejected here.
struct RootsView: View {
    @EnvironmentObject private var knowledge: LuunaKnowledgeStore
    @State private var selection: String?
    @State private var query = ""
    @State private var layout = KnowledgeLayout.cards

    var body: some View {
        if let view = knowledge.intent.value {
            let built = IntentGraphBuilder.build(view)
            VStack(spacing: 0) {
                TabDetailSplit(sideWidth: 340) {
                    graphArea(built, view: view)
                } side: {
                    side(view, graph: built.graph)
                }
                Hairline()
                LuunaTabFooter(name: "Intent", observation: knowledge.intent)
            }
        } else {
            LuunaTabState(
                name: "Intent", observation: knowledge.intent, emptyTitle: "No intent yet",
                emptyDescription: "Nothing has been accepted as this project's intent.", symbol: "leaf")
        }
    }

    @ViewBuilder private func graphArea(_ built: IntentGraphBuilder.Result, view: LuunaIntentView) -> some View {
        if built.graph.isEmpty {
            EmptyState(
                "No accepted intent yet",
                description: "Intent appears here once a person accepts it in Luuna. Pending proposals are listed "
                    + "beside.",
                systemImage: "leaf"
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(spacing: 0) {
                toolbar(view: view)
                    .padding(.horizontal, Space.s4)
                    .padding(.vertical, Space.s2)
                if layout == .cards {
                    IntentCards(view: view, query: query, selection: $selection)
                } else {
                    graph(built)
                }
            }
        }
    }

    private func toolbar(view: LuunaIntentView) -> some View {
        let countText = Text(Self.counts(view))
            .textRole(.caption, lineBox: false)
            .foregroundStyle(Theme.inkMuted)
            .fixedSize()
        let tabs = PillTabs(options: KnowledgeLayout.allCases, selection: $layout, title: \.title)
            .accessibilityLabel("Layout")
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: Space.s3) {
                SearchField("Search intent", text: $query)
                    .frame(maxWidth: 260)
                countText
                Spacer(minLength: Space.s2)
                tabs
            }
            VStack(alignment: .leading, spacing: Space.s2) {
                HStack(spacing: Space.s3) {
                    SearchField("Search intent", text: $query)
                        .frame(maxWidth: 260)
                    Spacer(minLength: 0)
                    tabs
                }
                countText
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func graph(_ built: IntentGraphBuilder.Result) -> some View {
        VStack(spacing: 0) {
            KnowledgeGraphCanvas(
                graph: built.graph, selection: $selection, query: query, accessibilityName: "Intent graph")
            VStack(alignment: .leading, spacing: Space.s1) {
                GraphLegend(graph: built.graph)
                if built.danglingEdges > 0 {
                    Text(
                        built.danglingEdges == 1
                            ? "1 relation names a node Luuna did not return and is not drawn."
                            : "\(built.danglingEdges) relations name nodes Luuna did not return and are not drawn."
                    )
                    .textRole(.caption, lineBox: false)
                    .foregroundStyle(Theme.inkMuted)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Space.s4)
            .padding(.vertical, Space.s2)
        }
    }

    static func counts(_ view: LuunaIntentView) -> String {
        let nodes = view.nodes.count == 1 ? "1 node" : "\(view.nodes.count) nodes"
        let edges = view.edges.count == 1 ? "1 relation" : "\(view.edges.count) relations"
        return "\(nodes) · \(edges)"
    }

    private func side(_ view: LuunaIntentView, graph: KnowledgeGraph) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.s5) {
                if let id = selection, let node = view.nodes.first(where: { $0.id == id }) {
                    nodeDetail(node, view: view)
                    Hairline()
                }
                proposals(view)
                Hairline()
                settings(view)
            }
            .padding(Space.s4)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func nodeDetail(_ node: LuunaIntentNode, view: LuunaIntentView) -> some View {
        VStack(alignment: .leading, spacing: Space.s3) {
            HStack(spacing: Space.s2) {
                Circle()
                    .fill(
                        GraphStyle.color(
                            group: node.kind.rawValue,
                            among: GraphStyle.groups(of: IntentGraphBuilder.build(view).graph))
                    )
                    .frame(width: 10, height: 10)
                Text(verbatim: node.slug)
                    .textRole(.sectionTitle, lineBox: false)
                    .foregroundStyle(Theme.ink)
                    .textSelection(.enabled)
                Spacer(minLength: 0)
                RowIconButton(symbol: "xmark", label: "Clear the selection") { selection = nil }
            }
            ChipFlow(spacing: Space.s1Half) {
                Tag(node.kind.rawValue)
                StatusBadge(node.status.rawValue, tone: LuunaStatusWords.tone(forNative: node.status))
                    .accessibilityLabel(Text(verbatim: "Status \(node.status.rawValue)"))
                ShortId(node.id, kind: "intent node id")
            }
            DetailBlock("Author") { Text(verbatim: node.author) }
            if let decided = node.decidedBy { DetailBlock("Decided by") { Text(verbatim: decided) } }
            DetailBlock("Created") { LuunaTimeText(raw: node.createdAt) }
            let related = view.edges.filter { $0.from == node.id || $0.to == node.id }
            if !related.isEmpty {
                DetailBlock("Relations") {
                    VStack(alignment: .leading, spacing: Space.s1) {
                        ForEach(related) { edge in
                            let other = edge.from == node.id ? edge.to : edge.from
                            let name = view.nodes.first { $0.id == other }?.slug ?? other
                            Text(
                                verbatim: edge.from == node.id
                                    ? "\(edge.rel.rawValue) → \(name)" : "\(name) → \(edge.rel.rawValue)")
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder private func proposals(_ view: LuunaIntentView) -> some View {
        VStack(alignment: .leading, spacing: Space.s3) {
            HStack(alignment: .firstTextBaseline, spacing: Space.s1Half) {
                Text("Open proposals")
                    .textRole(.sectionTitle, lineBox: false)
                    .foregroundStyle(Theme.ink)
                if let count = knowledge.proposals.value?.count, count > 0 {
                    Text("\(count)").monospacedDigit().foregroundStyle(Theme.inkMuted)
                }
            }
            .accessibilityAddTraits(.isHeader)
            if let proposals = knowledge.proposals.value {
                if proposals.isEmpty {
                    Text("No proposal is waiting for a person to decide.")
                        .textRole(.bodySmall, lineBox: false)
                        .foregroundStyle(Theme.inkMuted)
                }
                ForEach(proposals) { proposal in
                    ProposalCard(proposal: proposal, nodes: view.nodes)
                }
            }
            LuunaWorkNote(name: "Proposals", observation: knowledge.proposals)
            Text("Only a person accepts or rejects a proposal, in Luuna.")
                .textRole(.caption, lineBox: false)
                .foregroundStyle(Theme.inkMuted)
        }
    }

    private func settings(_ view: LuunaIntentView) -> some View {
        DisclosureGroup("Details") {
            VStack(alignment: .leading, spacing: Space.s1Half) {
                ForEach(view.settings.keys.sorted(), id: \.self) { key in
                    HStack(alignment: .firstTextBaseline, spacing: Space.s2) {
                        Text(verbatim: key)
                            .font(TextRole.monoCaption.font)
                            .foregroundStyle(Theme.inkMuted)
                        Spacer(minLength: Space.s2)
                        Text(verbatim: JSONText.compact(view.settings[key]))
                            .textRole(.bodySmall, lineBox: false)
                            .foregroundStyle(Theme.ink)
                            .textSelection(.enabled)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(.top, Space.s2)
        }
        .textRole(.label, lineBox: false)
    }
}

/// One pending proposal: its kind and status words, the relation it proposes, its reason and each cite.
private struct ProposalCard: View {
    let proposal: LuunaIntentProposal
    let nodes: [LuunaIntentNode]

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s2) {
            ChipFlow(spacing: Space.s1Half) {
                Tag(proposal.kind.rawValue)
                StatusBadge(proposal.status.rawValue, tone: LuunaStatusWords.tone(forNative: proposal.status))
                ShortId(proposal.id, kind: "proposal id")
            }
            if let relation {
                Text(verbatim: relation).textRole(.bodyStrong, lineBox: false).foregroundStyle(Theme.ink)
            }
            if let reason = proposal.reason, !reason.isEmpty {
                Text(verbatim: reason)
                    .textRole(.bodySmall, lineBox: false)
                    .foregroundStyle(Theme.inkBody)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(Array(proposal.cites.enumerated()), id: \.offset) { _, cite in
                VStack(alignment: .leading, spacing: Space.sHalf) {
                    Text(verbatim: "“\(cite.quote)”")
                        .textRole(.bodySmall, lineBox: false)
                        .foregroundStyle(Theme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(verbatim: "Cites \(name(cite.node))")
                        .textRole(.caption, lineBox: false)
                        .foregroundStyle(Theme.inkMuted)
                }
                .padding(.leading, Space.s2)
                .overlay(alignment: .leading) { Rectangle().fill(Theme.border).frame(width: 2) }
            }
            Text(verbatim: "By \(proposal.by)")
                .textRole(.caption, lineBox: false)
                .foregroundStyle(Theme.inkMuted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Space.s4)
        .surface(Theme.surfaceRaised, edge: Theme.edge, radius: Radius.card)
        .elevation(.e200)
        .textSelection(.enabled)
    }

    private var relation: String? {
        guard let from = proposal.from, let to = proposal.to else { return nil }
        let rel = proposal.rel?.rawValue ?? "→"
        return "\(name(from)) \(rel) \(name(to))"
    }

    private func name(_ id: String) -> String { nodes.first { $0.id == id }?.slug ?? id }
}
