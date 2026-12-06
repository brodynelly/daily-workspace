import XCTest

@testable import DailyCore

/// The pieces detectors are built from: the daily-section check, promise extraction and free-time arithmetic.
final class SentinelDetectorPartsTests: XCTestCase {
    func testDailySectionUnderItsHeading() {
        let empty = "# 2026-12-07\n\n## Daily Note\n\n   \n## Log\n- shipped"
        XCTAssertTrue(SentinelDailySection.isEmpty(empty, heading: "Daily Note"))
        let written = "# 2026-12-07\n\n## Daily Note\n- slept well\n## Log\n"
        XCTAssertFalse(SentinelDailySection.isEmpty(written, heading: "Daily Note"))
        XCTAssertTrue(SentinelDailySection.isEmpty("## Daily Note", heading: "Daily Note"), "heading on the last line")
    }

    func testDailySectionWithoutTheHeadingLooksAtTheWholeBody() {
        XCTAssertTrue(SentinelDailySection.isEmpty("---\ntags: daily\n---\n# 2026-12-07\n\n", heading: "Daily Note"))
        XCTAssertFalse(SentinelDailySection.isEmpty("# 2026-12-07\nWalked to work.", heading: "Daily Note"))
        XCTAssertTrue(SentinelDailySection.isEmpty("", heading: "Daily Note"))
    }

    func testPromisesKeepTheirKeyWordsAndSkipCheckboxes() {
        let text = "1. [x] need to pay rent\n* Remind me to book the dentist\nNothing to do here\nneed to go"
        let promises = CommitmentsLooseEndDetector.promises(in: text)
        XCTAssertEqual(promises.map(\.line), ["Remind me to book the dentist"])
        XCTAssertEqual(promises.first?.keyWords, ["book", "dentist"])
    }

    func testAPromiseIsMentionedByTwoKeyWordsOrItsOnlyOne() {
        XCTAssertTrue(CommitmentsLooseEndDetector.mentions(["vendor", "contract", "draft"], in: "the contract draft"))
        XCTAssertFalse(CommitmentsLooseEndDetector.mentions(["vendor", "contract", "draft"], in: "a draft"))
        XCTAssertTrue(CommitmentsLooseEndDetector.mentions(["dentist"], in: "dentist at 3"))
    }

    func testLongestGapBetweenBusyEvents() {
        let start = PlantedHoles.december(8, 9)
        let end = PlantedHoles.december(8, 18)
        let busy = [
            PlantedHoles.timed("a", PlantedHoles.december(8, 8), PlantedHoles.december(8, 10)),
            PlantedHoles.timed("b", PlantedHoles.december(8, 9, 30), PlantedHoles.december(8, 12)),
            PlantedHoles.timed("c", PlantedHoles.december(8, 13, 30), PlantedHoles.december(8, 17)),
        ]
        XCTAssertEqual(CalendarNoFreeHourDetector.longestGap(in: busy, from: start, to: end), 90 * 60)
        XCTAssertEqual(CalendarNoFreeHourDetector.longestGap(in: [], from: start, to: end), 9 * 3_600)
    }
}
