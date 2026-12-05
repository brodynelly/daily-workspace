import XCTest

@testable import AgentSessionsCore

final class TimestampTests: XCTestCase {
    func testParsesAgentTimestampsLikeISO8601DateFormatter() {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        for text in ["2026-11-26T04:30:15.123Z", "1999-12-31T23:59:59.999Z", "2024-02-29T00:00:00.000Z"] {
            let expected = Int64((formatter.date(from: text)!.timeIntervalSince1970 * 1000).rounded())
            XCTAssertEqual(Timestamp.milliseconds(iso: text), expected, text)
        }
        XCTAssertEqual(Timestamp.milliseconds(iso: "2026-11-26T04:30:15Z"), 1_795_667_415_000)
        XCTAssertEqual(Timestamp.milliseconds(iso: "2026-11-26T04:30:15+01:00"), 1_795_663_815_000)
    }

    func testRejectsMalformedTimestamps() {
        for text in ["", "2026-11-26", "2026-13-01T00:00:00Z", "2026-11-26T25:00:00Z", "not a date at all!!"] {
            XCTAssertNil(Timestamp.milliseconds(iso: text), text)
        }
    }
}
