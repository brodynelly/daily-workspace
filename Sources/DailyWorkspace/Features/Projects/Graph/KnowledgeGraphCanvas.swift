import DailyCore
import SwiftUI

/// The interactive force-directed graph shared by Projects › Expertise and Roots. Drawn in one `Canvas`: edges,
/// then nodes coloured by their native group, then labels. Pan by dragging the background, drag a node to place
/// it (it stays where it is dropped), pinch or use the zoom buttons, hover to light a node and its neighbours,
/// click to select (the screen shows the detail). A search query dims everything but its hits and their
/// neighbours. The layout (`ForceLayout`, DailyCore) glides to rest; under Reduce Motion it appears at rest.
/// Colour never states a status: groups are the runtime's own scope or kind words, named in the legend.
struct KnowledgeGraphCanvas: View {
    let graph: KnowledgeGraph
    @Binding var selection: String?
    var query: String = ""
    /// What the canvas reads as to VoiceOver ("Expertise graph").
    var accessibilityName: String

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var layout: ForceLayout?
    @State private var layoutGraph: KnowledgeGraph?
    @State private var hovered: String?
    @State private var zoom: CGFloat = 1
    @State private var pinchBase: CGFloat?
    @State private var offset: CGSize = .zero
    @State private var panBase: CGSize?
    @State private var draggedNode: String?
    @State private var size: CGSize = .zero
    @State private var running = false
    /// Set once the person pans, zooms or drags; until then the view keeps the whole graph framed.
    @State private var userMoved = false
    /// The query's hits and shown nodes, searched once per graph and query rather than on every redraw.
    @State private var searchCache = KnowledgeGraphSearchCache()

    static let zoomRange: ClosedRange<CGFloat> = 0.3...3

    var body: some View {
        canvas
            .overlay(alignment: .topTrailing) { zoomControls.padding(Space.s2) }
            .onGeometryChange(for: CGSize.self) {
                $0.size
            } action: {
                size = $0
                if !userMoved { fit() }
            }
            .task(id: GraphIdentity(graph)) { await prepare() }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(Text(accessibilityName))
            .accessibilityValue(Text(summary))
            .accessibilityChildren {
                ForEach(graph.nodes) { node in
                    Button(node.label) { selection = node.id }
                        .accessibilityValue(Text(verbatim: node.group))
                }
            }
    }

    // MARK: Drawing

    private var canvas: some View {
        Canvas { context, size in
            guard let layout else { return }
            draw(layout, in: &context, size: size)
        }
        .background(Theme.surface)
        .contentShape(Rectangle())
        .gesture(dragGesture)
        .simultaneousGesture(magnifyGesture)
        .onTapGesture(coordinateSpace: .local) { location in
            selection = hit(location)
        }
        .onContinuousHover(coordinateSpace: .local) { phase in
            switch phase {
            case .active(let location): hovered = hit(location)
            case .ended: hovered = nil
            }
        }
    }

    private func draw(_ layout: ForceLayout, in context: inout GraphicsContext, size: CGSize) {
        let focus = hovered ?? selection
        let lit = focus.map { graph.neighbours(of: $0).union([$0]) }
        let search = searchCache.search(query, in: graph)
        let shown = search.shown
        let hits = search.hits
        let point = { (id: String) in layout.positions[id].map { self.screen($0, size: size) } }
        let groups = GraphStyle.groups(of: graph)

        for edge in graph.edges {
            guard let from = point(edge.from), let to = point(edge.to) else { continue }
            let touchesFocus = focus.map { edge.touches($0) } ?? false
            let visible = shown.map { $0.contains(edge.from) && $0.contains(edge.to) } ?? true
            var opacity = visible ? GraphStyle.edgeOpacity(edge.kind) : 0.05
            if focus != nil { opacity = touchesFocus ? 0.9 : opacity * 0.35 }
            var path = Path()
            path.move(to: from)
            path.addLine(to: to)
            let width = (touchesFocus ? 1.8 : 1) * min(1 + (edge.weight - 1) * 0.35, 2.2)
            context.stroke(
                path, with: .color(GraphStyle.edgeColor(edge.kind).opacity(opacity)),
                style: StrokeStyle(lineWidth: width, lineCap: .round, dash: GraphStyle.dash(edge.kind)))
        }

        for node in graph.nodes {
            guard let center = point(node.id) else { continue }
            let radius = GraphStyle.radius(node.kind) * min(max(zoom, 0.7), 1.4)
            let rect = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
            let visible = shown?.contains(node.id) ?? true
            let dimmed = !visible || (lit.map { !$0.contains(node.id) } ?? false)
            let color = GraphStyle.color(group: node.group, among: groups)
            context.fill(Circle().path(in: rect), with: .color(color.opacity(dimmed ? 0.18 : 1)))
            if node.kind == .hub {
                context.stroke(
                    Circle().path(in: rect.insetBy(dx: -3, dy: -3)), with: .color(color.opacity(dimmed ? 0.1 : 0.45)),
                    lineWidth: 2)
            }
            if node.id == selection || hits.contains(node.id) {
                context.stroke(
                    Circle().path(in: rect.insetBy(dx: -4, dy: -4)), with: .color(Theme.accent), lineWidth: 2)
            }
            guard showsLabel(node, lit: lit, hits: hits, dimmed: dimmed) else { continue }
            let label = context.resolve(
                Text(verbatim: node.label)
                    .font(node.kind == .hub ? TextRole.label.font : TextRole.caption.font)
                    .foregroundColor(dimmed ? Theme.inkMuted : Theme.ink))
            let origin = CGPoint(x: center.x, y: center.y + radius + 4)
            let measured = label.measure(in: CGSize(width: 320, height: 60))
            // A halo in the canvas colour keeps labels legible where edges cross them.
            let halo = CGRect(
                x: origin.x - measured.width / 2 - 4, y: origin.y - 1, width: measured.width + 8,
                height: measured.height + 2)
            context.fill(
                RoundedRectangle(cornerRadius: Radius.sm).path(in: halo),
                with: .color(Theme.surface.opacity(dimmed ? 0.5 : 0.85)))
            context.draw(label, at: origin, anchor: .top)
        }
    }

    private func showsLabel(_ node: KnowledgeGraph.Node, lit: Set<String>?, hits: Set<String>, dimmed: Bool) -> Bool {
        if node.kind != .record { return true }
        if hits.contains(node.id) || node.id == selection { return true }
        if let lit, lit.contains(node.id) { return true }
        return zoom >= 1.6 && !dimmed
    }

    // MARK: Geometry

    private func screen(_ point: GraphPoint, size: CGSize) -> CGPoint {
        CGPoint(
            x: size.width / 2 + offset.width + CGFloat(point.x) * zoom,
            y: size.height / 2 + offset.height + CGFloat(point.y) * zoom)
    }

    private func model(_ location: CGPoint) -> GraphPoint {
        GraphPoint(
            x: Double((location.x - size.width / 2 - offset.width) / zoom),
            y: Double((location.y - size.height / 2 - offset.height) / zoom))
    }

    private func hit(_ location: CGPoint) -> String? {
        layout?.node(near: model(location), within: Double(18 / zoom))
    }

    // MARK: Gestures

    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .local)
            .onChanged { value in
                if draggedNode == nil, panBase == nil {
                    if let node = hit(value.startLocation) {
                        draggedNode = node
                    } else {
                        panBase = offset
                    }
                }
                userMoved = true
                if let node = draggedNode {
                    layout?.pin(node, at: model(value.location))
                    startRunning()
                } else if let base = panBase {
                    offset = CGSize(
                        width: base.width + value.translation.width, height: base.height + value.translation.height)
                }
            }
            .onEnded { _ in
                if draggedNode != nil { layout?.reheat() }
                draggedNode = nil
                panBase = nil
                startRunning()
            }
    }

    private var magnifyGesture: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                let base = pinchBase ?? zoom
                pinchBase = base
                userMoved = true
                zoom = clamp(base * value.magnification)
            }
            .onEnded { _ in pinchBase = nil }
    }

    private var zoomControls: some View {
        HStack(spacing: Space.s1) {
            RowIconButton(symbol: "minus.magnifyingglass", label: "Zoom out") {
                userMoved = true
                zoom = clamp(zoom / 1.25)
            }
            RowIconButton(symbol: "plus.magnifyingglass", label: "Zoom in") {
                userMoved = true
                zoom = clamp(zoom * 1.25)
            }
            RowIconButton(symbol: "arrow.down.right.and.arrow.up.left", label: "Fit the graph") {
                userMoved = false
                fit()
            }
        }
        .padding(Space.s1)
        .surface(Theme.surfaceRaised, edge: Theme.border, radius: Radius.md)
    }

    private func clamp(_ value: CGFloat) -> CGFloat {
        min(max(value, Self.zoomRange.lowerBound), Self.zoomRange.upperBound)
    }

    /// Centres the graph and zooms so every node fits with a margin (room for labels at the sides), up to 2.2×
    /// so a small graph fills the canvas instead of sitting in a corner of it.
    private func fit() {
        guard let layout, size.width > 0, size.height > 0 else { return }
        let bounds = layout.bounds
        let width = CGFloat(bounds.max.x - bounds.min.x) + 220
        let height = CGFloat(bounds.max.y - bounds.min.y) + 140
        zoom = clamp(min(size.width / max(width, 1), size.height / max(height, 1), 2.2))
        let middle = GraphPoint(x: (bounds.min.x + bounds.max.x) / 2, y: (bounds.min.y + bounds.max.y) / 2)
        offset = CGSize(width: -CGFloat(middle.x) * zoom, height: -CGFloat(middle.y) * zoom)
    }

    // MARK: Simulation

    /// A new graph lays out from its stable starting positions (keeping where known nodes were). Under Reduce
    /// Motion the layout is settled at once; otherwise most of it is settled at once and the rest glides.
    /// The settling steps run off the main actor (`ForceLayout.settled`); a result for a graph that changed or a
    /// task that was cancelled meanwhile is dropped.
    private func prepare() async {
        let target = graph
        guard layoutGraph != target else { return }
        guard
            let next = await ForceLayout.settled(
                target, seed: layout?.positions ?? [:], maximumSteps: reduceMotion ? 800 : 160),
            target == graph
        else { return }
        layout = next
        layoutGraph = target
        userMoved = false
        fit()
        startRunning()
    }

    private func startRunning() {
        guard !running, !reduceMotion else {
            if reduceMotion { layout?.settle(maximumSteps: 400) }
            return
        }
        running = true
        Task { @MainActor in
            defer { running = false }
            for _ in 0..<600 {
                guard var current = layout else { return }
                let moved = current.step()
                layout = current
                if !userMoved { fit() }
                if moved <= current.parameters.restingSpeed, draggedNode == nil { return }
                try? await Task.sleep(nanoseconds: 16_000_000)
            }
        }
    }

    private var summary: String {
        let edges = graph.edges.count
        return "\(graph.nodes.count) nodes, \(edges) \(edges == 1 ? "connection" : "connections")"
    }
}

/// A graph's identity for `.task(id:)`: a new identity starts a new layout.
private struct GraphIdentity: Equatable {
    let nodes: [String]
    let edges: Int

    init(_ graph: KnowledgeGraph) {
        nodes = graph.nodes.map(\.id)
        edges = graph.edges.count
    }
}

/// How the graph draws its groups and edge kinds, from theme tokens. Shared with the legend.
enum GraphStyle {
    /// The graph's groups in the order they first appear.
    static func groups(of graph: KnowledgeGraph) -> [String] {
        var seen = Set<String>()
        return graph.nodes.map(\.group).filter { seen.insert($0).inserted }
    }

    /// A native group word to a chart colour: the Atlas scope ladder keeps fixed colours; other words (intent
    /// kinds) take the palette in their order among `groups`, so no two groups of one graph share a colour.
    static func color(group: String, among groups: [String] = []) -> Color {
        switch group {
        case "project": return Theme.chart1
        case "process": return Theme.chart3
        case "user": return Theme.chart5
        default:
            let palette = [Theme.chart2, Theme.chart4, Theme.chart1, Theme.chart3, Theme.chart5]
            let others = groups.filter { !["project", "process", "user"].contains($0) }
            let index = others.firstIndex(of: group) ?? Int(ForceLayout.stableHash(group) % UInt64(palette.count))
            return palette[index % palette.count]
        }
    }

    static func edgeColor(_ kind: KnowledgeGraph.EdgeKind) -> Color {
        switch kind {
        case .scope: return Theme.borderStrong
        case .provenance: return Theme.chart4
        case .terms: return Theme.chart2
        case .relation: return Theme.inkMuted
        }
    }

    static func edgeOpacity(_ kind: KnowledgeGraph.EdgeKind) -> Double {
        switch kind {
        case .scope: return 0.45
        case .provenance, .terms: return 0.6
        case .relation: return 0.75
        }
    }

    static func dash(_ kind: KnowledgeGraph.EdgeKind) -> [CGFloat] {
        kind == .provenance ? [4, 3] : []
    }

    static func radius(_ kind: KnowledgeGraph.NodeKind) -> CGFloat {
        switch kind {
        case .hub: return 13
        case .record: return 6
        case .intent: return 9
        }
    }

    static func edgeName(_ kind: KnowledgeGraph.EdgeKind) -> String {
        switch kind {
        case .scope: return "Scope"
        case .provenance: return "Same source file"
        case .terms: return "Shared terms"
        case .relation: return "Relation"
        }
    }
}

/// The legend under a graph: each group's colour with its native word, and each edge kind present.
struct GraphLegend: View {
    let graph: KnowledgeGraph

    var body: some View {
        let groups = GraphStyle.groups(of: graph)
        let kinds = KnowledgeGraph.EdgeKind.allCases.filter { kind in graph.edges.contains { $0.kind == kind } }
        ChipFlow(spacing: Space.s3) {
            ForEach(groups, id: \.self) { group in
                HStack(spacing: Space.s1) {
                    Circle().fill(GraphStyle.color(group: group, among: groups)).frame(width: 8, height: 8)
                    Text(verbatim: group)
                }
                .accessibilityElement(children: .combine)
            }
            ForEach(kinds, id: \.self) { kind in
                HStack(spacing: Space.s1) {
                    Capsule().fill(GraphStyle.edgeColor(kind)).frame(width: 14, height: 2)
                    Text(GraphStyle.edgeName(kind))
                }
                .accessibilityElement(children: .combine)
            }
        }
        .textRole(.caption, lineBox: false)
        .foregroundStyle(Theme.inkMuted)
    }
}
