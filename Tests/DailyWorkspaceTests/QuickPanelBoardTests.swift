import AppKit
import DailyCore
import SwiftUI
import XCTest

@testable import DailyWorkspace

@MainActor
final class QuickPanelBoardTests: XCTestCase {
    private func makePanel(work: FakeLuunaWorkReader = SnapshotLuuna.workReader()) async -> (
        QuickPanelController, AppModel
    ) {
        let keys = FakeKeyStore()
        keys.fake(LuunaSettings.account(for: .standard)).key = "fixture-token"
        let model = AppModel(
            dependencies: .test(luunaReader: SnapshotLuuna.reader(), luunaWorkReader: work, luunaKeys: keys))
        await model.luuna.refresh()
        model.projects.selectLuuna(LuunaProjectBinding(origin: model.luuna.origin, projectID: "daily-workspace"))
        await model.luunaWork.refresh()
        let panel = QuickPanelController()
        panel.model = model
        return (panel, model)
    }

    private func press(_ panel: QuickPanelController, _ keys: String) {
        for key in keys { XCTAssertTrue(panel.handleKey(keyCode: 0, characters: String(key)), "\(key)") }
    }

    func testVimKeysWalkLanesAndCardsWithoutChangingTheBoard() async throws {
        let (panel, model) = await makePanel()
        press(panel, "b")
        XCTAssertEqual(panel.currentRoute, .board)
        let board = try XCTUnwrap(model.luunaWork.board.value)
        let before = board
        press(panel, "j")
        XCTAssertEqual(panel.board.cursor.selectedCard(in: board)?.title, "Mail as its own screen")
        press(panel, "l")
        XCTAssertEqual(panel.board.cursor.lane, 1, "l moves lanes, not open")
        XCTAssertEqual(panel.board.cursor.selectedCard(in: board)?.ticketID, "tkt_1a2b3c4d5e6f")
        press(panel, "h")
        XCTAssertEqual(panel.currentRoute, .board, "h moves lanes, not back")
        press(panel, "Ggg")
        XCTAssertEqual(panel.board.cursor.card, 0)
        XCTAssertEqual(model.luunaWork.board.value, before, "Keys never change the runtime's board")
    }

    func testFilterAndClickOpenTheDisplayedTicket() async throws {
        let (panel, model) = await makePanel()
        panel.currentRoute = .board
        let native = try XCTUnwrap(model.luunaWork.board.value)
        panel.focusSearch()
        panel.query = "MAIL backlog"
        let filtered = try XCTUnwrap(panel.currentBoard)
        XCTAssertEqual(filtered.columns.flatMap(\.cards).map(\.title), ["Mail as its own screen"])
        XCTAssertTrue(panel.handleKey(keyCode: 36))
        XCTAssertEqual(panel.focusedPane, "document")
        panel.focusSearch()
        panel.pendingVimPrefix = "g"
        panel.selectBoardCard(lane: 0, card: 100, openDetail: true)
        XCTAssertEqual(panel.focusedPane, "document")
        XCTAssertNil(panel.pendingVimPrefix)
        XCTAssertEqual(panel.board.cursor.card, 0)
        XCTAssertEqual(model.luunaWork.selectedTicketID, "tkt_8e7d6c5b4a3f")
        panel.query = "no matching ticket"
        XCTAssertFalse(panel.board.showsDetail)
        XCTAssertEqual(panel.boardStat?.count, "0")
        panel.query = ""
        XCTAssertEqual(panel.currentBoard?.laneCount, native.columns.count)
        XCTAssertEqual(model.luunaWork.board.value, native)
    }

    /// Holding j or l sends repeat events; they move the Board's cursor, never the list selection under it.
    func testHeldBoardKeysRepeatOnTheBoard() async throws {
        func held(_ character: String, keyCode: UInt16) throws -> NSEvent {
            try XCTUnwrap(
                NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                    characters: character, charactersIgnoringModifiers: character, isARepeat: true,
                    keyCode: keyCode))
        }
        let (panel, model) = await makePanel()
        press(panel, "b")
        let board = try XCTUnwrap(model.luunaWork.board.value)
        let selection = panel.selectedIndex
        XCTAssertTrue(panel.handleKey(try held("j", keyCode: 38)))
        XCTAssertEqual(panel.board.cursor.card, 1, "A held j moves to the next card")
        XCTAssertEqual(panel.board.cursor.selectedCard(in: board)?.title, "Mail as its own screen")
        XCTAssertTrue(panel.handleKey(try held("l", keyCode: 37)))
        XCTAssertEqual(panel.board.cursor.lane, 1, "A held l moves to the next lane")
        XCTAssertTrue(panel.handleKey(try held("k", keyCode: 40)))
        XCTAssertEqual(panel.board.cursor.card, 0)
        XCTAssertEqual(panel.selectedIndex, selection, "The list selection under the Board does not move")
        XCTAssertEqual(panel.currentRoute, .board)
    }

    func testReturnOpensTheTicketDetailAndClosesIt() async {
        let (panel, model) = await makePanel()
        press(panel, "b")
        XCTAssertTrue(panel.handleKey(keyCode: 36))
        XCTAssertTrue(panel.board.showsDetail)
        XCTAssertEqual(model.luunaWork.selectedTicketID, "tkt_5d4c3b2a1f0e")
        press(panel, "h")
        XCTAssertFalse(panel.board.showsDetail)
        XCTAssertEqual(panel.currentRoute, .board)
    }

    func testBracketsSwitchProjectInTheRuntimesOrderAndAreLeftOutOfTheRouteCycle() async {
        let (panel, model) = await makePanel()
        press(panel, "b]")
        XCTAssertEqual(model.projects.selectedLuuna?.projectID, "luuna")
        XCTAssertEqual(panel.currentRoute, .board)
        press(panel, "[[")
        XCTAssertEqual(model.projects.selectedLuuna?.projectID, "realestaterelated-platform", "[ wraps")
        panel.navigate(to: .usage)
        press(panel, "]")
        XCTAssertNotEqual(panel.currentRoute, .board, "Board is reached with b, not by cycling")
    }

    func testAnUnreadableBoardSaysWhyAndIsNeverEmpty() {
        let origin = LuunaOrigin.standard
        XCTAssertEqual(
            QuickPanelBoardView.unreadText(.unauthorized, origin: origin, project: "Daily Workspace"),
            "Board could not be read: the token is missing or was refused (Settings › Luuna).")
        XCTAssertEqual(
            QuickPanelBoardView.unreadText(.unavailable(.notChecked), origin: origin, project: "Daily Workspace"),
            "Reading the board…")
        XCTAssertEqual(
            QuickPanelBoardView.unreadText(.populated, origin: origin, project: nil),
            "Choose a Luuna project with [ or ], or on Projects.")
    }

    /// The lanes that fit always include the cursor's lane, fill the row and never start past the end.
    func testTheLaneWindowAlwaysShowsTheCursorsLane() {
        for count in 0...11 {
            for visible in 1...6 {
                for remembered in -1...12 {
                    for cursor in 0..<max(1, count) {
                        let first = QuickPanelBoardView.firstVisibleLane(
                            remembered: remembered, cursor: cursor, visible: visible, count: count)
                        XCTAssertGreaterThanOrEqual(first, 0)
                        guard count > visible else {
                            XCTAssertEqual(first, 0)
                            continue
                        }
                        XCTAssertLessThanOrEqual(first + visible, count, "the window is always full")
                        XCTAssertTrue((first..<first + visible).contains(cursor), "the cursor's lane is shown")
                    }
                }
            }
        }
        XCTAssertEqual(QuickPanelBoardView.visibleLanes(available: 880, lanes: 5), 4)
        XCTAssertEqual(QuickPanelBoardView.visibleLanes(available: 100, lanes: 5), 1)
    }

    func testTheBoardLaysOutInThePascalSkin() async throws {
        let (panel, model) = await makePanel()
        press(panel, "bll")
        XCTAssertTrue(panel.handleKey(keyCode: 36))
        await model.luunaWork.waitForSelectedTicketDetail()
        XCTAssertEqual(model.luunaWork.selectedTicket.value?.id, "tkt_7f3a91c2e4b5")
        for appearance in SnapshotAppearance.allCases {
            // The panel draws over HUD glass; a dark backing stands in for it.
            let host = NSHostingView(
                rootView: QuickPanelPascalSkin(controller: panel).workspaceEnvironment(model)
                    .background(Color.black.opacity(0.85)))
            host.appearance = appearance.appearance
            host.frame = NSRect(x: 0, y: 0, width: 1060, height: 680)
            host.layoutSubtreeIfNeeded()
            RunLoopSpin.spin(for: 0.2)
            guard let folder = ProcessInfo.processInfo.environment["DW_SNAPSHOT_DIR"],
                let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)
            else { continue }
            host.cacheDisplay(in: host.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])?
                .write(
                    to: URL(fileURLWithPath: folder).appendingPathComponent(
                        "quickPanel-board-\(appearance.rawValue)-1060.png"))
        }
    }
}
