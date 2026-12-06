import DailyCore
import SwiftUI

/// How Expertise and Roots show their records: cards (the default) or the force-directed graph.
enum KnowledgeLayout: String, CaseIterable, Hashable {
    case cards, graph

    var title: String { self == .cards ? "Cards" : "Graph" }

    /// The adaptive grid knowledge cards sit in.
    static var columns: [GridItem] { [GridItem(.adaptive(minimum: 240, maximum: 420), spacing: Space.s3)] }
}

/// A group of knowledge cards under a heading: an inline icon badge, its name and count, then
/// its cards in an adaptive grid.
struct KnowledgeCardGroup<Content: View>: View {
    let name: String
    let count: Int
    var wash: Wash = .lilac
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s2) {
            HStack(spacing: Space.s2) {
                Image(systemName: "circle.grid.2x2")
                    .iconRole(.inline)
                    .foregroundStyle(Theme.inkMuted)
                    .frame(width: Metrics.controlSm, height: Metrics.controlSm)
                    .surface(Theme.softFill, radius: Radius.sm)
                    .accessibilityHidden(true)
                Text(verbatim: name.capitalized)
                    .textRole(.sectionTitle, lineBox: false)
                    .foregroundStyle(Theme.ink)
                Text(verbatim: "\(count)")
                    .textRole(.caption, lineBox: false)
                    .monospacedDigit()
                    .foregroundStyle(Theme.inkMuted)
                    .padding(.horizontal, Space.s2)
                    .padding(.vertical, Space.sHalf)
                    .surface(Theme.softFill, radius: Radius.full)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: KnowledgeLayout.columns, alignment: .leading, spacing: Space.s3) { content }
        }
    }
}

/// A knowledge record on a clean neutral card with hover and selected states.
struct KnowledgeCard<Footer: View>: View {
    let title: String
    var detail: String?
    var wash: Wash = .lilac
    let selected: Bool
    let action: () -> Void
    @ViewBuilder var footer: Footer

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: Space.s2) {
                Text(verbatim: title)
                    .textRole(.bodyStrong, lineBox: false)
                    .foregroundStyle(Theme.ink)
                    .multilineTextAlignment(.leading)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                if let detail, !detail.isEmpty {
                    Text(verbatim: detail)
                        .textRole(.bodySmall, lineBox: false)
                        .foregroundStyle(Theme.inkBody)
                        .multilineTextAlignment(.leading)
                        .lineLimit(4)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                footer
            }
            .padding(Space.s4)
            .frame(maxWidth: .infinity, minHeight: 112, alignment: .topLeading)
            .surface(Theme.surfaceRaised, edge: cardEdge, radius: Radius.card)
            .elevation(.e200)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .animation(Motion.stateChange(reduceMotion: reduceMotion), value: hovered)
        .animation(Motion.stateChange(reduceMotion: reduceMotion), value: selected)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var cardEdge: Color {
        if selected { return Theme.accent }
        return hovered ? Theme.borderStrong : Theme.edge
    }
}

/// Expertise as cards: Atlas memories grouped by scope, filtered by the search. A card's
/// title is the memory's first line; its footer the provenance (a file or a source) in the monospaced system face.
struct ExpertiseCards: View {
    let records: [LuunaMemoryRecord]
    let query: String
    @Binding var selection: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.s5) {
                let groups = Self.grouped(Self.filtered(records, query: query))
                if groups.isEmpty {
                    EmptyState("No memory matches “\(query)”", systemImage: "magnifyingglass")
                }
                ForEach(groups, id: \.scope) { group in
                    KnowledgeCardGroup(name: group.scope, count: group.records.count, wash: wash(group.scope)) {
                        ForEach(group.records) { record in
                            KnowledgeCard(
                                title: ExpertiseGraphBuilder.label(record.content),
                                detail: Self.detail(of: record.content), wash: wash(group.scope),
                                selected: selection == record.id
                            ) {
                                selection = selection == record.id ? nil : record.id
                            } footer: {
                                Text(verbatim: record.provenance)
                                    .textRole(.monoCaption, lineBox: false)
                                    .foregroundStyle(Theme.inkMuted)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                        }
                    }
                }
            }
            .padding(Space.s4)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    static func filtered(_ records: [LuunaMemoryRecord], query: String) -> [LuunaMemoryRecord] {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return records }
        return records.filter {
            $0.content.localizedCaseInsensitiveContains(text) || $0.provenance.localizedCaseInsensitiveContains(text)
        }
    }

    /// Records by scope in first-seen order.
    static func grouped(_ records: [LuunaMemoryRecord]) -> [(scope: String, records: [LuunaMemoryRecord])] {
        var order: [String] = []
        var byScope: [String: [LuunaMemoryRecord]] = [:]
        for record in records {
            let scope = record.scope.rawValue
            if byScope[scope] == nil { order.append(scope) }
            byScope[scope, default: []].append(record)
        }
        return order.map { ($0, byScope[$0] ?? []) }
    }

    private func wash(_ scope: String) -> Wash { Wash.stable(for: scope) }

    /// The whole memory for the card's body, unless the title already says all of it.
    static func detail(of content: String) -> String? {
        let label = ExpertiseGraphBuilder.label(content)
        let flat = content.split(whereSeparator: \.isNewline).joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
        return flat == label ? nil : flat
    }
}

/// Roots as cards: the accepted intent's nodes grouped by kind, with Luuna's status and
/// how many relations touch it. Filtered by the search on slug, kind and status.
struct IntentCards: View {
    let view: LuunaIntentView
    let query: String
    @Binding var selection: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.s5) {
                let groups = Self.grouped(Self.filtered(view.nodes, query: query))
                if groups.isEmpty {
                    EmptyState("No intent matches “\(query)”", systemImage: "magnifyingglass")
                }
                ForEach(groups, id: \.kind) { group in
                    KnowledgeCardGroup(name: group.kind, count: group.nodes.count, wash: Wash.stable(for: group.kind)) {
                        ForEach(group.nodes) { node in
                            card(node, wash: Wash.stable(for: group.kind))
                        }
                    }
                }
            }
            .padding(Space.s4)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func card(_ node: LuunaIntentNode, wash: Wash) -> some View {
        let relations = view.edges.filter { $0.from == node.id || $0.to == node.id }.count
        return KnowledgeCard(title: node.slug, wash: wash, selected: selection == node.id) {
            selection = selection == node.id ? nil : node.id
        } footer: {
            HStack(spacing: Space.s1Half) {
                StatusBadge(node.status.rawValue, tone: LuunaStatusWords.tone(forNative: node.status))
                    .accessibilityLabel(Text(verbatim: "Status \(node.status.rawValue)"))
                Spacer(minLength: 0)
                Text(relations == 1 ? "1 relation" : "\(relations) relations")
                    .textRole(.caption, lineBox: false)
                    .foregroundStyle(Theme.inkMuted)
            }
        }
    }

    static func filtered(_ nodes: [LuunaIntentNode], query: String) -> [LuunaIntentNode] {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return nodes }
        return nodes.filter {
            $0.slug.localizedCaseInsensitiveContains(text) || $0.kind.rawValue.localizedCaseInsensitiveContains(text)
                || $0.status.rawValue.localizedCaseInsensitiveContains(text)
        }
    }

    /// Nodes by kind in first-seen order.
    static func grouped(_ nodes: [LuunaIntentNode]) -> [(kind: String, nodes: [LuunaIntentNode])] {
        var order: [String] = []
        var byKind: [String: [LuunaIntentNode]] = [:]
        for node in nodes {
            let kind = node.kind.rawValue
            if byKind[kind] == nil { order.append(kind) }
            byKind[kind, default: []].append(node)
        }
        return order.map { ($0, byKind[$0] ?? []) }
    }
}
