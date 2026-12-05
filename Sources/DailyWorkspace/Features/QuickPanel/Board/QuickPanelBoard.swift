import AppKit
import DailyCore
import Foundation

/// The Quick Panel Board screen's own state: the keyboard cursor and whether the ticket detail is open. The board,
/// projects and ticket come from the same stores as Projects › Board (`LuunaWorkStore`, `LuunaStore`,
/// `ProjectsStore`); nothing here is written to Luuna.
@MainActor
final class QuickPanelBoard: ObservableObject {
    @Published var cursor = LuunaBoardCursor()
    @Published var showsDetail = false

    func reset() {
        cursor = LuunaBoardCursor()
        showsDetail = false
    }
}

/// A presentation-only selection of native cards. Search, keyboard movement and clicks share its indices.
struct QuickPanelBoardResults: LuunaBoardNavigation {
    struct Lane {
        let column: LuunaBoardColumn
        let cards: [LuunaBoardCard]
    }

    let columns: [Lane]
    var laneCount: Int { columns.count }
    func cards(inLane index: Int) -> [LuunaBoardCard] { columns[index].cards }

    init(_ board: LuunaBoard, query: String) {
        let filter = QuickPanelSearch.Query(query)
        columns = board.columns.compactMap { lane in
            guard !filter.isEmpty else { return Lane(column: lane.column, cards: lane.cards) }
            let matches = lane.cards.filter { card in
                filter.matches(
                    .init(
                        title: card.title, detail: card.ticketID ?? "", group: lane.column.title,
                        badge: card.state?.rawValue ?? "", keywords: card.runID ?? ""))
            }
            return matches.isEmpty ? nil : Lane(column: lane.column, cards: matches)
        }
    }
}

/// Keys for the Board screen: h/l lanes, j/k cards, gg/G first/last card, Return opens the ticket detail (Return,
/// h or Esc closes it), [ and ] switch project. Every other key falls through to the panel.
extension QuickPanelController {
    var boardActive: Bool {
        currentRoute == .board && workspacePath == nil && sessionPage == nil && !aiPopup.isVisible
            && !palette.isVisible
    }

    var currentBoard: QuickPanelBoardResults? {
        model?.luunaWork.board.value.map { QuickPanelBoardResults($0, query: query) }
    }

    /// The stats bar's count on Board: the board's cards, or nil (no count) before the board was read.
    var boardStat: (count: String, unit: String)? {
        guard currentRoute == .board else { return nil }
        guard let board = currentBoard else { return ("—", "cards") }
        let count = board.columns.reduce(0) { $0 + $1.cards.count }
        return ("\(count)", count == 1 ? "card" : "cards")
    }

    func loadBoard() {
        board.showsDetail = false
        guard let model else { return }
        Task {
            await model.luunaWork.refresh()
            if let value = currentBoard { board.cursor.clamp(to: value) }
        }
    }

    func handleBoardKey(keyCode: UInt16, characters: String, modifiers: NSEvent.ModifierFlags) -> Bool? {
        guard boardActive, modifiers.isDisjoint(with: [.command, .option, .control]) else { return nil }
        let isReturn = keyCode == 36 || keyCode == 76
        if focusedPane == "command" {
            guard isReturn else { return nil }
            focusedPane = "document"
            return true
        }
        let key = characters.count == 1 ? characters.first : nil
        if board.showsDetail {
            guard isReturn || keyCode == 53 || key == "h" else { return nil }
            board.showsDetail = false
            return true
        }
        if isReturn {
            openSelectedBoardCard()
            return true
        }
        guard let key else { return nil }
        if pendingVimPrefix == "g" {
            pendingVimPrefix = nil
            if key == "g" {
                moveBoard { $0.moveCard(to: 0, in: $1) }
                return true
            }
        }
        guard let action = Self.boardKeys[key] else { return nil }
        action(self)
        return true
    }

    /// A held h, j, k or l keeps moving through lanes and cards on the Board, as a press does; without this the
    /// repeat would reach the generic vim keys and move the list selection hidden under the Board. Other repeats
    /// (Return, g, brackets) are not board moves and fall through.
    func handleBoardRepeat(_ event: NSEvent) -> Bool? {
        let characters = event.charactersIgnoringModifiers ?? ""
        guard ["h", "j", "k", "l"].contains(characters), !board.showsDetail else { return nil }
        return handleBoardKey(keyCode: event.keyCode, characters: characters, modifiers: event.modifierFlags)
    }

    private static let boardKeys: [Character: @MainActor (QuickPanelController) -> Void] = [
        "h": { $0.moveBoard { $0.moveLane(by: -1, in: $1) } },
        "l": { $0.moveBoard { $0.moveLane(by: 1, in: $1) } },
        "j": { $0.moveBoard { $0.moveCard(by: 1, in: $1) } },
        "k": { $0.moveBoard { $0.moveCard(by: -1, in: $1) } },
        "G": { $0.moveBoard { $0.moveCard(to: .max, in: $1) } },
        "g": { $0.pendingVimPrefix = "g" },
        "[": { $0.cycleBoardProject(reverse: true) },
        "]": { $0.cycleBoardProject(reverse: false) },
    ]

    private func moveBoard(_ move: (inout LuunaBoardCursor, QuickPanelBoardResults) -> Void) {
        guard let value = currentBoard else { return }
        move(&board.cursor, value)
    }

    /// Return: the selected ticket's detail, read with `lu show-ticket` through the shared work store.
    func openSelectedBoardCard() {
        guard let model, let value = currentBoard, let card = board.cursor.selectedCard(in: value),
            let ticketID = card.ticketID
        else { return }
        model.luunaWork.selectTicket(ticketID)
        board.showsDetail = true
        Task { await model.luunaWork.refreshSelectedTicket() }
    }

    func selectBoardCard(lane: Int, card: Int, openDetail: Bool) {
        guard let value = currentBoard, value.columns.indices.contains(lane) else { return }
        focusedPane = "document"
        pendingVimPrefix = nil
        var cursor = LuunaBoardCursor(lane: lane, card: card)
        cursor.clamp(to: value)
        board.cursor = cursor
        if openDetail {
            openSelectedBoardCard()
        } else if board.showsDetail {
            if value.columns[lane].cards.indices.contains(card), value.columns[lane].cards[card].ticketID != nil {
                openSelectedBoardCard()
            } else {
                board.showsDetail = false
            }
        }
    }

    /// [ / ]: the previous or next runtime project, in `lu projects` order. Selecting it is the same selection as
    /// the Projects screen, so the main window follows.
    func cycleBoardProject(reverse: Bool) {
        guard let model else { return }
        let ids = model.luuna.projects.value?.map(\.id) ?? []
        guard
            let next = LuunaBoardCursor.adjacent(
                ids, to: model.projects.selectedLuuna?.projectID, reverse: reverse)
        else { return }
        board.reset()
        model.projects.selectLuuna(LuunaProjectBinding(origin: model.luuna.origin, projectID: next))
    }

    var boardHints: [(String, String)]? {
        guard boardActive, focusedPane != "command" else { return nil }
        if board.showsDetail { return [("↵/h/esc", "Close detail"), ("q", "Hide")] }
        return [
            ("h/l", "Lanes"), ("j/k", "Cards"), ("↵", "Ticket"), ("[ ]", "Project"), ("r", "Refresh"),
            ("1-0", "Panels"), ("q", "Hide"),
        ]
    }
}
