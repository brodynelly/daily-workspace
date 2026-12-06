import AppKit
import DailyCore
import Foundation

/// The Quick Panel Board screen's own state: the keyboard cursor, whether the ticket detail is open, and a ticket
/// change waiting for `y` or reporting why it failed. The board, projects and ticket come from the same stores as
/// Projects › Board (`LuunaWorkStore`, `LuunaStore`, `ProjectsStore`). Ticket changes (approved 2026-12-05) go
/// through `LuunaWorkStore` to `lu` and are shown only once the runtime has been read again.
@MainActor
final class QuickPanelBoard: ObservableObject {
    @Published var cursor = LuunaBoardCursor() {
        didSet { if cursor != oldValue { invalidatePresentation() } }
    }
    @Published var showsDetail = false {
        didSet { if showsDetail != oldValue { invalidatePresentation() } }
    }
    /// A close or reopen asked for with x or o, waiting for y.
    @Published var confirmation: QuickPanelBoardConfirmation?
    /// Why the last ticket key did nothing or a change failed; cleared by the next Board key.
    @Published var notice: String?
    /// A ticket read or change is running; ticket keys wait for it.
    @Published private(set) var isBusy = false
    /// The running read or change, so a test can wait for it.
    private(set) var work: Task<Void, Never>?
    private(set) var presentationGeneration = 0
    /// Opens a ticket document in the popup editor; tests replace it.
    var present: @MainActor (QuickPanelNoteDocument) -> Void = { QuickPanelNotePopup.present($0) }

    func reset() {
        cursor = LuunaBoardCursor()
        showsDetail = false
        invalidatePresentation()
        notice = nil
    }

    /// A pending read can no longer present UI for the previous Board context.
    func invalidatePresentation() {
        presentationGeneration += 1
        if confirmation != nil { confirmation = nil }
    }

    /// Runs one ticket read or change; false (and nothing runs) while another is running.
    @discardableResult
    func run(_ operation: @escaping @MainActor () async -> Void) -> Bool {
        guard !isBusy else { return false }
        isBusy = true
        work = Task { [weak self] in
            await operation()
            self?.isBusy = false
        }
        return true
    }
}

/// A close or reopen that waits for `y`, at the revision the Board read.
struct QuickPanelBoardConfirmation: Equatable {
    enum Change: Equatable {
        case close, reopen

        var verb: String { self == .close ? "Close" : "Reopen" }
        var done: String { self == .close ? "Closed" : "Reopened" }
    }

    let change: Change
    let ticketID: String
    let revision: Int
    /// The project the question was asked in; the change goes there even if the Board has moved on.
    let binding: LuunaProjectBinding

    var prompt: String { "\(change.verb) \(ticketID)? y to confirm, esc to cancel" }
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
/// h or Esc closes it), [ and ] switch project; n, e, x and o create, edit, close and reopen tickets (x and o after
/// y). Every other key falls through to the panel.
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
        if let handled = handleBoardChangeKey(key, keyCode: keyCode) { return handled }
        if board.showsDetail { return closeBoardDetail(key, keyCode: keyCode) }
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

    /// While a close or reopen waits, y runs it, n or Esc cancels it and every other key is held back; otherwise n,
    /// e, x and o start a ticket change. Any other key clears the last notice and continues.
    private func handleBoardChangeKey(_ key: Character?, keyCode: UInt16) -> Bool? {
        if board.confirmation != nil {
            if key == "y" {
                confirmBoardChange()
            } else if key == "n" || keyCode == 53 {
                board.confirmation = nil
            }
            return true
        }
        board.notice = nil
        guard let key, let change = Self.boardChangeKeys[key] else { return nil }
        change(self)
        return true
    }

    /// Return, h or Esc closes the open ticket detail; other keys fall through.
    private func closeBoardDetail(_ key: Character?, keyCode: UInt16) -> Bool? {
        guard keyCode == 36 || keyCode == 76 || keyCode == 53 || key == "h" else { return nil }
        board.showsDetail = false
        return true
    }

    /// A held h, j, k or l keeps moving through lanes and cards on the Board, as a press does; without this the
    /// repeat would reach the generic vim keys and move the list selection hidden under the Board. Other repeats
    /// (Return, g, brackets) are not board moves and fall through.
    func handleBoardRepeat(_ event: NSEvent) -> Bool? {
        let characters = event.charactersIgnoringModifiers ?? ""
        guard ["h", "j", "k", "l"].contains(characters), !board.showsDetail, board.confirmation == nil else {
            return nil
        }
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

    /// Footer hints, each naming what its key does here (mx-9666cd): ticket keys only while the Board can write, e/x/o
    /// only for a selected ticket, and x or o by that ticket's native status.
    var boardHints: [(String, String)]? {
        guard boardActive, focusedPane != "command" else { return nil }
        if let confirmation = board.confirmation {
            return [("y", "\(confirmation.change.verb) ticket"), ("n/esc", "Cancel")]
        }
        let changes = boardChangeHints
        if board.showsDetail { return changes + [("↵/h/esc", "Close detail"), ("q", "Hide")] }
        return [("h/l", "Lanes"), ("j/k", "Cards"), ("↵", "Ticket")] + changes + [
            ("[ ]", "Project"), ("r", "Refresh"), ("q", "Hide"),
        ]
    }
}
