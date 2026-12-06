import DailyCore
import SwiftUI

/// Projects › Expertise: the project's Atlas memory (`lu memory <project> --json`, never `--include-user`) as
/// Playroom cards grouped by scope (`ExpertiseCards`, the default) or as a force-directed graph. Scope hubs (project, process) hold their records; records are joined when their
/// provenance cites the same file or their content shares salient terms (`ExpertiseGraphBuilder`). Search dims
/// all but the matches and their neighbours; a selected node's content, provenance, hash and connections show in
/// the detail column. Read-only.
struct ExpertiseView: View {
    @EnvironmentObject private var knowledge: LuunaKnowledgeStore
    @State private var selection: String?
    @State private var query = ""
    @State private var layout = KnowledgeLayout.cards

    var body: some View {
        if let records = knowledge.memory.value, !records.isEmpty {
            let graph = ExpertiseGraphBuilder.build(records)
            VStack(spacing: 0) {
                TabDetailSplit {
                    VStack(spacing: 0) {
                        toolbar(records: records, graph: graph)
                            .padding(.horizontal, Space.s4)
                            .padding(.vertical, Space.s2)
                        if layout == .cards {
                            ExpertiseCards(records: records, query: query, selection: $selection)
                        } else {
                            KnowledgeGraphCanvas(
                                graph: graph, selection: $selection, query: query, accessibilityName: "Expertise graph")
                            GraphLegend(graph: graph)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, Space.s4)
                                .padding(.vertical, Space.s2)
                        }
                    }
                } side: {
                    ExpertiseDetail(records: records, graph: graph, selection: $selection)
                }
                Hairline()
                LuunaTabFooter(name: "Memory", observation: knowledge.memory)
            }
        } else {
            LuunaTabState(
                name: "Memory", observation: knowledge.memory, emptyTitle: "No project memory yet",
                emptyDescription: "Atlas holds no project or process memory for this project.", symbol: "brain")
        }
    }

    private func toolbar(records: [LuunaMemoryRecord], graph: KnowledgeGraph) -> some View {
        let countText = Text(Self.counts(records, graph: graph))
            .textRole(.caption, lineBox: false)
            .foregroundStyle(Theme.inkMuted)
            .fixedSize()
        let tabs = PillTabs(options: KnowledgeLayout.allCases, selection: $layout, title: \.title)
            .accessibilityLabel("Layout")
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: Space.s3) {
                SearchField("Search memory", text: $query)
                    .frame(maxWidth: 260)
                countText
                Spacer(minLength: Space.s2)
                tabs
            }
            VStack(alignment: .leading, spacing: Space.s2) {
                HStack(spacing: Space.s3) {
                    SearchField("Search memory", text: $query)
                        .frame(maxWidth: 260)
                    Spacer(minLength: 0)
                    tabs
                }
                countText
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    static func counts(_ records: [LuunaMemoryRecord], graph: KnowledgeGraph) -> String {
        let links = graph.edges.filter { $0.kind != .scope }.count
        let memories = records.count == 1 ? "1 memory" : "\(records.count) memories"
        return "\(memories) · \(links == 1 ? "1 link" : "\(links) links")"
    }
}

/// The detail column: the selected record or scope hub, or how to read the graph.
private struct ExpertiseDetail: View {
    let records: [LuunaMemoryRecord]
    let graph: KnowledgeGraph
    @Binding var selection: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.s4) {
                if let id = selection, let record = records.first(where: { $0.id == id }) {
                    recordDetail(record)
                } else if let id = selection, let hub = graph.node(id), hub.kind == .hub {
                    hubDetail(hub)
                } else {
                    guide
                }
            }
            .padding(Space.s4)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var guide: some View {
        VStack(alignment: .leading, spacing: Space.s2) {
            Text("Project memory")
                .textRole(.sectionTitle, lineBox: false)
                .foregroundStyle(Theme.ink)
            Text(
                "Each card is a memory Atlas holds for this project, grouped by its scope. Click one to read it "
                    + "whole. In Graph, lines join memories that cite the same file or share terms."
            )
            .textRole(.bodySmall, lineBox: false)
            .foregroundStyle(Theme.inkBody)
            .fixedSize(horizontal: false, vertical: true)
            Text("Private user memory is never read.")
                .textRole(.caption, lineBox: false)
                .foregroundStyle(Theme.inkMuted)
        }
    }

    private func recordDetail(_ record: LuunaMemoryRecord) -> some View {
        VStack(alignment: .leading, spacing: Space.s4) {
            HStack(spacing: Space.s2) {
                Circle().fill(GraphStyle.color(group: record.scope.rawValue)).frame(width: 10, height: 10)
                Tag(record.scope.rawValue)
                Spacer(minLength: 0)
                RowIconButton(symbol: "xmark", label: "Clear the selection") { selection = nil }
            }
            DetailBlock("Memory") { Text(verbatim: record.content) }
            DetailBlock("Provenance") {
                Text(verbatim: record.provenance).textRole(.bodySmall, lineBox: false).foregroundStyle(Theme.inkBody)
            }
            DetailBlock("Identity") {
                VStack(alignment: .leading, spacing: Space.s1) {
                    ShortId(record.id, kind: "memory id")
                    ShortId(record.hash, kind: "content hash")
                    if let created = record.createdAt {
                        LuunaTimeText(raw: created).textRole(.caption, lineBox: false).foregroundStyle(Theme.inkMuted)
                    }
                }
            }
            connections(record.id)
        }
    }

    private func hubDetail(_ hub: KnowledgeGraph.Node) -> some View {
        let members = records.filter { $0.scope.rawValue == hub.group }
        return VStack(alignment: .leading, spacing: Space.s3) {
            HStack(spacing: Space.s2) {
                Circle().fill(GraphStyle.color(group: hub.group)).frame(width: 10, height: 10)
                Text(verbatim: "\(hub.group) scope")
                    .textRole(.sectionTitle, lineBox: false)
                    .foregroundStyle(Theme.ink)
                Spacer(minLength: 0)
                RowIconButton(symbol: "xmark", label: "Clear the selection") { selection = nil }
            }
            Text(members.count == 1 ? "1 memory" : "\(members.count) memories")
                .textRole(.caption, lineBox: false)
                .foregroundStyle(Theme.inkMuted)
            ForEach(members) { record in
                Button {
                    selection = record.id
                } label: {
                    Text(verbatim: ExpertiseGraphBuilder.label(record.content))
                        .textRole(.bodySmall, lineBox: false)
                        .foregroundStyle(Theme.accentText)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder private func connections(_ id: String) -> some View {
        let edges = graph.edges(touching: id).filter { $0.kind != .scope }
        if !edges.isEmpty {
            DetailBlock("Connections") {
                VStack(alignment: .leading, spacing: Space.s2) {
                    ForEach(Array(edges.enumerated()), id: \.offset) { _, edge in
                        if let other = edge.other(than: id), let node = graph.node(other) {
                            Button {
                                selection = other
                            } label: {
                                VStack(alignment: .leading, spacing: Space.sHalf) {
                                    Text(verbatim: node.label)
                                        .textRole(.bodySmall, lineBox: false)
                                        .foregroundStyle(Theme.accentText)
                                        .multilineTextAlignment(.leading)
                                    Text(verbatim: "\(GraphStyle.edgeName(edge.kind)): \(edge.label)")
                                        .textRole(.caption, lineBox: false)
                                        .foregroundStyle(Theme.inkMuted)
                                        .multilineTextAlignment(.leading)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }
}
