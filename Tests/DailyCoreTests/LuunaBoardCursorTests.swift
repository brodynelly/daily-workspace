import XCTest

@testable import DailyCore

final class LuunaBoardCursorTests: XCTestCase {
    private func board(_ lanes: [Int]) throws -> LuunaBoard {
        let columns = lanes.enumerated().map { lane, count in
            let cards = (0..<count).map { card in
                #"{"column":"l\#(lane)","kind":"ticket","project_id":"p","title":"c\#(lane)-\#(card)","ticket_id":"t\#(lane)-\#(card)"}"#
            }
            return #"{"column":{"id":"l\#(lane)","title":"Lane \#(lane)"},"cards":[\#(cards.joined(separator: ","))]}"#
        }
        return try JSONDecoder().decode(
            LuunaBoard.self, from: Data(#"{"columns":[\#(columns.joined(separator: ","))]}"#.utf8))
    }

    func testMovesStayInsideTheBoardAndKeepTheRowWhereTheLaneHasOne() throws {
        let board = try board([3, 0, 2])
        var cursor = LuunaBoardCursor()
        cursor.moveCard(by: 2, in: board)
        XCTAssertEqual(cursor.selectedCard(in: board)?.title, "c0-2")
        cursor.moveCard(by: 5, in: board)
        XCTAssertEqual(cursor.card, 2, "j stops at the last card")
        cursor.moveLane(by: 1, in: board)
        XCTAssertEqual(cursor.lane, 1)
        XCTAssertNil(cursor.selectedCard(in: board), "An empty lane selects no card")
        cursor.moveLane(by: 1, in: board)
        XCTAssertEqual(cursor.selectedCard(in: board)?.title, "c2-0", "An empty lane forgot the row")
        cursor.moveCard(to: .max, in: board)
        XCTAssertEqual(cursor.selectedCard(in: board)?.title, "c2-1")
        cursor.moveLane(by: 9, in: board)
        XCTAssertEqual(cursor.lane, 2, "l stops at the last lane")
        cursor.moveLane(by: -9, in: board)
        XCTAssertEqual(cursor.lane, 0)
        cursor.moveCard(to: 0, in: board)
        XCTAssertEqual(cursor.selectedCard(in: board)?.title, "c0-0")
    }

    func testARefreshedSmallerBoardClampsTheCursor() throws {
        var cursor = LuunaBoardCursor(lane: 4, card: 7)
        cursor.clamp(to: try board([1, 2]))
        XCTAssertEqual(cursor, LuunaBoardCursor(lane: 1, card: 1))
        cursor.clamp(to: try board([]))
        XCTAssertEqual(cursor, LuunaBoardCursor())
        XCTAssertNil(cursor.selectedCard(in: try board([])))
    }

    func testProjectsCycleInTheRuntimesOrderAndWrap() {
        let ids = ["a", "b", "c"]
        XCTAssertEqual(LuunaBoardCursor.adjacent(ids, to: "a", reverse: false), "b")
        XCTAssertEqual(LuunaBoardCursor.adjacent(ids, to: "c", reverse: false), "a")
        XCTAssertEqual(LuunaBoardCursor.adjacent(ids, to: "a", reverse: true), "c")
        XCTAssertEqual(LuunaBoardCursor.adjacent(ids, to: nil, reverse: false), "a")
        XCTAssertEqual(LuunaBoardCursor.adjacent(ids, to: "gone", reverse: true), "c")
        XCTAssertNil(LuunaBoardCursor.adjacent([], to: "a", reverse: false))
    }
}
