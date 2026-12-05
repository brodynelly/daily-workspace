import XCTest

@testable import DailyWorkspace

final class CalendarKeyTests: XCTestCase {
    func testKeysMoveDaysAndWeeksAndOpenTheEditor() {
        XCTAssertEqual(CalendarKey("j"), .move(days: 1))
        XCTAssertEqual(CalendarKey("k"), .move(days: -1))
        XCTAssertEqual(CalendarKey("n"), .move(days: 7))
        XCTAssertEqual(CalendarKey("p"), .move(days: -7))
        XCTAssertEqual(CalendarKey("t"), .today)
        XCTAssertEqual(CalendarKey("c"), .newEvent)
        XCTAssertNil(CalendarKey("x"))
        for character in CalendarKey.characters { XCTAssertNotNil(CalendarKey(String(character))) }
    }
}
