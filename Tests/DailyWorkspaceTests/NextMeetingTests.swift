import SwiftUI
import XCTest

@testable import DailyWorkspace

final class NextMeetingTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func event(
        _ id: String, start: TimeInterval, length: TimeInterval = 1800, allDay: Bool = false,
        location: String? = nil
    ) -> AgendaEvent {
        AgendaEvent(
            identifier: id, id: id, title: id, start: now.addingTimeInterval(start),
            end: now.addingTimeInterval(start + length), isAllDay: allDay, calendarID: "c", calendarTitle: "Work",
            color: .blue, location: location)
    }

    func testFindsTheMeetingOnNowOrNextAndItsLink() {
        let events = [
            event("done", start: -3600), event("allday", start: -60, length: 86400, allDay: true),
            event("later", start: 7200), event("soon", start: 600, location: "Zoom https://zoom.us/j/123 pw 9"),
        ]
        let next = NextMeeting.find(in: events, now: now)
        XCTAssertEqual(next?.event.id, "soon")
        XCTAssertEqual(next?.joinURL?.host, "zoom.us")
        XCTAssertEqual(next?.countdown(now: now), "in 10 min")
        XCTAssertNil(NextMeeting.find(in: [event("far", start: 13 * 3600)], now: now))
        XCTAssertNil(NextMeeting.joinURL(in: "Room 4"))
    }
}
