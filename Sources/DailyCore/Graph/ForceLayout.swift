import Foundation

/// A point in layout space (points, origin at the graph's centre).
public struct GraphPoint: Equatable, Sendable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }

    public static let zero = GraphPoint(x: 0, y: 0)

    public static func + (lhs: GraphPoint, rhs: GraphPoint) -> GraphPoint {
        GraphPoint(x: lhs.x + rhs.x, y: lhs.y + rhs.y)
    }
    public static func - (lhs: GraphPoint, rhs: GraphPoint) -> GraphPoint {
        GraphPoint(x: lhs.x - rhs.x, y: lhs.y - rhs.y)
    }
    public static func * (lhs: GraphPoint, rhs: Double) -> GraphPoint { GraphPoint(x: lhs.x * rhs, y: lhs.y * rhs) }
    public static func *= (lhs: inout GraphPoint, rhs: Double) { lhs = lhs * rhs }

    public var length: Double { (x * x + y * y).squareRoot() }

    public func distance(to other: GraphPoint) -> Double { (self - other).length }
}

/// A deterministic force-directed layout (Fruchterman–Reingold style): every pair of nodes repels, every edge is a
/// spring, a weak gravity keeps the graph centred, and velocities are damped so it comes to rest. Starting
/// positions come from a stable hash of each node's id, so the same graph always lays out the same way, in tests
/// and between launches. Nodes the person drags are pinned and never moved by the forces.
///
/// The work per step is O(n²) in nodes, fine for the few hundred records a project's memory holds.
public struct ForceLayout: Equatable, Sendable {
    public struct Parameters: Equatable, Sendable {
        public var repulsion: Double = 5200
        public var springLength: Double = 96
        /// Rest length of a record's edge to its scope hub.
        public var hubSpringLength: Double = 150
        public var springStrength: Double = 0.035
        public var gravity: Double = 0.012
        public var damping: Double = 0.78
        public var maximumSpeed: Double = 36
        /// The layout counts as settled once the largest move in a step is below this.
        public var restingSpeed: Double = 0.12

        public init() {}
    }

    public private(set) var positions: [String: GraphPoint]
    public private(set) var pinned: Set<String> = []
    public private(set) var steps = 0
    public let parameters: Parameters

    private let ids: [String]
    private let springs: [Spring]
    private var velocities: [String: GraphPoint]

    private struct Spring: Equatable, Sendable {
        let from: String
        let to: String
        let length: Double
        let strength: Double
    }

    public init(graph: KnowledgeGraph, parameters: Parameters = Parameters(), seed: [String: GraphPoint] = [:]) {
        self.parameters = parameters
        ids = graph.nodes.map(\.id)
        let hubs = Set(graph.nodes.filter { $0.kind == .hub }.map(\.id))
        springs = graph.edges.map { edge in
            let toHub = hubs.contains(edge.from) || hubs.contains(edge.to)
            return Spring(
                from: edge.from, to: edge.to,
                length: toHub ? parameters.hubSpringLength : parameters.springLength,
                strength: parameters.springStrength * min(edge.weight, 4) / (toHub ? 2 : 1))
        }
        var positions: [String: GraphPoint] = [:]
        let radius = 40 * Double(max(graph.nodes.count, 1)).squareRoot()
        for (index, id) in ids.enumerated() {
            if let kept = seed[id] {
                positions[id] = kept
                continue
            }
            // A golden-angle spiral, nudged by the id's hash so ties do not line up.
            let hash = Self.stableHash(id)
            let angle = Double(index) * 2.399_963 + Double(hash % 628) / 100
            let distance = radius * (Double(index) + 0.5).squareRoot() / Double(max(ids.count, 1)).squareRoot()
            positions[id] = GraphPoint(x: cos(angle) * distance, y: sin(angle) * distance)
        }
        self.positions = positions
        velocities = Dictionary(uniqueKeysWithValues: ids.map { ($0, GraphPoint.zero) })
    }

    public var isEmpty: Bool { ids.isEmpty }

    /// FNV-1a over the UTF-8 bytes: unlike `Hasher`, the same in every process.
    public static func stableHash(_ text: String) -> UInt64 {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return hash
    }

    /// Advances the simulation one step and returns the largest distance any node moved.
    @discardableResult
    public mutating func step() -> Double {
        guard !ids.isEmpty else { return 0 }
        var forces = Dictionary(uniqueKeysWithValues: ids.map { ($0, GraphPoint.zero) })
        addRepulsion(to: &forces)
        addSprings(to: &forces)
        var largest = 0.0
        for id in ids {
            guard !pinned.contains(id), let position = positions[id] else {
                velocities[id] = .zero
                continue
            }
            let force = (forces[id] ?? .zero) - position * parameters.gravity
            var velocity = ((velocities[id] ?? .zero) + force) * parameters.damping
            let speed = velocity.length
            if speed > parameters.maximumSpeed { velocity *= parameters.maximumSpeed / speed }
            velocities[id] = velocity
            positions[id] = position + velocity
            largest = max(largest, velocity.length)
        }
        steps += 1
        return largest
    }

    /// Repulsion between every pair of nodes.
    private func addRepulsion(to forces: inout [String: GraphPoint]) {
        for (index, first) in ids.enumerated() {
            guard let a = positions[first] else { continue }
            for second in ids[(index + 1)...] {
                guard let b = positions[second] else { continue }
                var delta = a - b
                var distanceSquared = delta.x * delta.x + delta.y * delta.y
                if distanceSquared < 0.01 {
                    // Coincident nodes: separate them along a direction from their ids, the same every run.
                    let angle = Double(Self.stableHash(first + "|" + second) % 628) / 100
                    delta = GraphPoint(x: cos(angle), y: sin(angle))
                    distanceSquared = 1
                }
                let distance = distanceSquared.squareRoot()
                let push = delta * (parameters.repulsion / distanceSquared / distance)
                forces[first] = (forces[first] ?? .zero) + push
                forces[second] = (forces[second] ?? .zero) - push
            }
        }
    }

    /// Springs along edges.
    private func addSprings(to forces: inout [String: GraphPoint]) {
        for spring in springs {
            guard let a = positions[spring.from], let b = positions[spring.to] else { continue }
            let delta = b - a
            let distance = max(delta.length, 0.01)
            let pull = delta * (spring.strength * (distance - spring.length) / distance)
            forces[spring.from] = (forces[spring.from] ?? .zero) + pull
            forces[spring.to] = (forces[spring.to] ?? .zero) - pull
        }
    }

    /// True once a step moves no node more than `restingSpeed`.
    public var isSettled: Bool {
        ids.allSatisfy { pinned.contains($0) || (velocities[$0]?.length ?? 0) <= parameters.restingSpeed }
            && steps > 0
    }

    /// Steps until settled or `maximumSteps`, and returns the steps taken. Used under Reduce Motion (the graph
    /// appears at rest) and in tests.
    @discardableResult
    public mutating func settle(maximumSteps: Int = 600) -> Int {
        var taken = 0
        while taken < maximumSteps {
            let moved = step()
            taken += 1
            if moved <= parameters.restingSpeed { break }
        }
        return taken
    }

    /// A new layout of `graph` from `seed`, settled for up to `maximumSteps` on a background thread, so the
    /// quadratic steps never run on the main actor. Returns nil when the calling task was cancelled meanwhile.
    public static func settled(
        _ graph: KnowledgeGraph, seed: [String: GraphPoint] = [:], maximumSteps: Int
    ) async -> ForceLayout? {
        let layout = await Task.detached(priority: .userInitiated) {
            var layout = ForceLayout(graph: graph, seed: seed)
            layout.settle(maximumSteps: maximumSteps)
            return layout
        }.value
        return Task.isCancelled ? nil : layout
    }

    /// Holds a node at `point` (a drag); the forces no longer move it.
    public mutating func pin(_ id: String, at point: GraphPoint) {
        guard positions[id] != nil else { return }
        positions[id] = point
        velocities[id] = .zero
        pinned.insert(id)
    }

    public mutating func unpin(_ id: String) {
        pinned.remove(id)
    }

    /// Gives the settled layout a small push so it relaxes again after a drag.
    public mutating func reheat() {
        steps = 0
        for id in ids where !pinned.contains(id) {
            velocities[id] = GraphPoint(x: 0.5, y: 0)
        }
    }

    /// The smallest box holding every node, as (min, max); zero for an empty layout.
    public var bounds: (min: GraphPoint, max: GraphPoint) {
        let points = Array(positions.values)
        guard let first = points.first else { return (.zero, .zero) }
        var low = first
        var high = first
        for point in points.dropFirst() {
            low = GraphPoint(x: min(low.x, point.x), y: min(low.y, point.y))
            high = GraphPoint(x: max(high.x, point.x), y: max(high.y, point.y))
        }
        return (low, high)
    }

    /// The node nearest `point` within `radius`, for hit testing.
    public func node(near point: GraphPoint, within radius: Double) -> String? {
        var best: (id: String, distance: Double)?
        for id in ids {
            guard let position = positions[id] else { continue }
            let distance = position.distance(to: point)
            if distance <= radius, distance < (best?.distance ?? .infinity) { best = (id, distance) }
        }
        return best?.id
    }
}
