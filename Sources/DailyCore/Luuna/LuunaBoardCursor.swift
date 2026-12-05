import Foundation

/// The ordered cards visible to a board cursor, including a filtered board in the Quick Panel.
public protocol LuunaBoardNavigation {
    var laneCount: Int { get }
    func cards(inLane index: Int) -> [LuunaBoardCard]
}

extension LuunaBoard: LuunaBoardNavigation {
    public var laneCount: Int { columns.count }
    public func cards(inLane index: Int) -> [LuunaBoardCard] { columns[index].cards }
}

/// A keyboard position on a `LuunaBoard`: a lane and a card within it. Presentation only; it never reorders,
/// moves or filters cards, and lanes keep the runtime's order. Every move clamps against the board it is given,
/// so a refreshed board with fewer lanes or cards never leaves the cursor out of range.
public struct LuunaBoardCursor: Equatable, Sendable {
    public private(set) var lane = 0
    public private(set) var card = 0

    public init(lane: Int = 0, card: Int = 0) {
        self.lane = max(0, lane)
        self.card = max(0, card)
    }

    /// Keep the position inside `board`: the last lane at most, and the last card of that lane (0 when empty).
    public mutating func clamp(to board: some LuunaBoardNavigation) {
        guard board.laneCount > 0 else {
            lane = 0
            card = 0
            return
        }
        lane = min(max(0, lane), board.laneCount - 1)
        card = min(max(0, card), max(0, board.cards(inLane: lane).count - 1))
    }

    /// h/l: the neighbouring lane, keeping the card row where that lane has one.
    public mutating func moveLane(by offset: Int, in board: some LuunaBoardNavigation) {
        lane += offset
        clamp(to: board)
    }

    /// j/k: the neighbouring card in this lane.
    public mutating func moveCard(by offset: Int, in board: some LuunaBoardNavigation) {
        card += offset
        clamp(to: board)
    }

    /// gg / G: the first card, or the last with `Int.max`.
    public mutating func moveCard(to index: Int, in board: some LuunaBoardNavigation) {
        card = index
        clamp(to: board)
    }

    /// The card under the cursor, or nil in an empty lane.
    public func selectedCard(in board: some LuunaBoardNavigation) -> LuunaBoardCard? {
        guard lane < board.laneCount else { return nil }
        let cards = board.cards(inLane: lane)
        return cards.indices.contains(card) ? cards[card] : nil
    }

    /// The project after (or before, with `reverse`) `current` in `ids`, wrapping. The first (or last) when
    /// `current` is not listed; nil when there is no project.
    public static func adjacent(_ ids: [String], to current: String?, reverse: Bool) -> String? {
        guard !ids.isEmpty else { return nil }
        guard let current, let index = ids.firstIndex(of: current) else {
            return reverse ? ids.last : ids.first
        }
        let next = (index + (reverse ? -1 : 1) + ids.count) % ids.count
        return ids[next]
    }
}
