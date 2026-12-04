import SwiftUI
import XCTest

@testable import DailyWorkspace

/// The Calendar screen's access bar, its week grid arithmetic, the month grid and how an event's time reads.
@MainActor
final class CalendarLayoutTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        calendar.firstWeekday = 1
        return calendar
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) throws -> Date {
        try XCTUnwrap(
            calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute)))
    }

    private func event(
        _ title: String, start: Date, minutes: Int, allDay: Bool = false, location: String? = nil
    ) -> AgendaEvent {
        AgendaEvent(
            identifier: title, id: title, title: title, start: start,
            end: start.addingTimeInterval(TimeInterval(minutes * 60)), isAllDay: allDay, calendarID: "work",
            calendarTitle: "Work", color: .blue, location: location)
    }

    // MARK: Access

    func testTheBarOffersWhatThePermissionStateOffersForEachStatus() {
        XCTAssertNil(CalendarAccess.banner(for: .authorized), "Allowed access shows no bar")
        XCTAssertEqual(CalendarAccess.banner(for: .notRequested)?.action, .request)
        XCTAssertEqual(CalendarAccess.banner(for: .denied)?.action, .openSettings)
        XCTAssertEqual(CalendarAccess.banner(for: .restricted)?.action, .openSettings)
        XCTAssertNotNil(CalendarAccess.banner(for: .unavailable))
        XCTAssertNil(CalendarAccess.banner(for: .unavailable)?.action, "No control can help, so none is offered")
        XCTAssertEqual(CalendarAccess.Action.request.title, "Allow access…")
        XCTAssertEqual(CalendarAccess.Action.openSettings.title, "Open System Settings")
    }

    func testTheBarCarriesTheAccessToneAndOneSentenceNeverGreen() throws {
        for status in [PermissionStatus.notRequested, .denied, .restricted, .unavailable] {
            let banner = try XCTUnwrap(CalendarAccess.banner(for: status))
            XCTAssertEqual(banner.tone, status.tone)
            XCTAssertNotEqual(banner.tone, .success, "Green is earned: only allowed access is success")
            XCTAssertTrue(banner.message.hasSuffix("."))
            XCTAssertEqual(banner.message.filter { $0 == "." }.count, 1, "One sentence: \(banner.message)")
            XCTAssertFalse(banner.message.localizedCaseInsensitiveContains("please"))
        }
    }

    func testNewEventIsOfferedOnlyOnceAccessIsAllowed() {
        XCTAssertTrue(CalendarAccess.offersNewEvent(.authorized))
        for status in [PermissionStatus.notRequested, .denied, .restricted, .unavailable] {
            XCTAssertFalse(CalendarAccess.offersNewEvent(status), "\(status)")
        }
    }

    // MARK: Week grid

    func testTheWeekIsSevenDaysFromItsStart() throws {
        let week = try XCTUnwrap(calendar.dateInterval(of: .weekOfYear, for: try date(2026, 11, 26)))
        let days = CalendarGrid.days(of: week, calendar: calendar)
        XCTAssertEqual(days.count, 7)
        XCTAssertEqual(days.first, try date(2026, 11, 22))
        XCTAssertEqual(days.last, try date(2026, 11, 28))
    }

    func testTheGridOpensOnTheWorkingMorning() {
        XCTAssertEqual(CalendarGrid.y(minute: 8 * 60), 8 * CalendarGrid.hourHeight)
        XCTAssertEqual(CalendarGrid.dayHeight, 24 * CalendarGrid.hourHeight)
        XCTAssertLessThan(CalendarGrid.openingHour, 8, "8 AM is in view when the grid appears")
        XCTAssertGreaterThanOrEqual(CalendarGrid.openingHour, 6)
    }

    func testTheGridOpensWhereTheCurrentTimeCanBeSeen() {
        func target(_ hour: Int, _ minute: Int, visible: Double) -> (Int, UnitPoint) {
            let opening = CalendarGrid.openingTarget(nowMinute: hour * 60 + minute, visibleHours: visible)
            return (opening.hour, opening.anchor)
        }
        let away = CalendarGrid.openingTarget(nowMinute: nil, visibleHours: 9)
        XCTAssertEqual(away.hour, CalendarGrid.openingHour, "Another week opens on the working morning")
        XCTAssertEqual(away.anchor, .top)

        // Early: the hour before now at the top, so the line and its label clear the all-day row.
        XCTAssertTrue(target(6, 48, visible: 9) == (5, .top))
        XCTAssertTrue(target(7, 10, visible: 9) == (6, .top), "Just after the opening hour is too close to the top")
        XCTAssertTrue(target(0, 20, visible: 9) == (0, .top))
        // In the working day: the morning stays in view.
        XCTAssertTrue(target(7, 20, visible: 9) == (7, .top))
        XCTAssertTrue(target(14, 59, visible: 9) == (7, .top))
        // Below the visible hours: now's hour centred.
        XCTAssertTrue(target(16, 30, visible: 9) == (16, .center), "860 × 620 shows about 7 AM to 4 PM")
        XCTAssertTrue(target(19, 30, visible: 14) == (7, .top), "A tall window still shows 7:30 PM from 7 AM")
        XCTAssertTrue(target(21, 30, visible: 14) == (21, .center))
        XCTAssertTrue(target(23, 50, visible: 14) == (23, .center))
    }

    func testOnlyTheWeekHoldingTodayFollowsTheClock() throws {
        let week = DateInterval(start: try date(2026, 11, 22), duration: 7 * 24 * 3600)
        XCTAssertTrue(CalendarGrid.week(week, holds: try date(2026, 11, 26, 9), calendar: calendar))
        XCTAssertFalse(CalendarGrid.week(week, holds: try date(2026, 12, 1, 9), calendar: calendar))
    }

    func testShortEventsKeepRoomForTheirTitleAndLongOnesShowTheirTime() {
        XCTAssertEqual(CalendarGrid.blockHeight(minutes: 5), CalendarGrid.minimumBlock)
        XCTAssertEqual(CalendarGrid.titleLines(height: CalendarGrid.blockHeight(minutes: 15)), 1)
        XCTAssertGreaterThan(CalendarGrid.titleLines(height: CalendarGrid.blockHeight(minutes: 60)), 1)
    }

    func testAnHourLabelGivesWayToTheCurrentTimeOnly() {
        XCTAssertTrue(CalendarGrid.showsLabel(hour: 9, nowMinute: nil))
        XCTAssertFalse(CalendarGrid.showsLabel(hour: 9, nowMinute: 9 * 60 + 5))
        XCTAssertFalse(CalendarGrid.showsLabel(hour: 10, nowMinute: 9 * 60 + 50))
        XCTAssertTrue(CalendarGrid.showsLabel(hour: 9, nowMinute: 9 * 60 + 30))
        XCTAssertEqual(CalendarGrid.minute(of: try date(2026, 11, 26, 14, 45), calendar: calendar), 14 * 60 + 45)
    }

    func testAllDayAndTimedEventsGoToTheirOwnRows() throws {
        let day = try date(2026, 11, 26)
        let allDay = event("Offsite", start: day, minutes: 24 * 60, allDay: true)
        let timed = event("Standup", start: try date(2026, 11, 26, 9, 30), minutes: 15)
        let tomorrow = event("Dentist", start: try date(2026, 11, 27, 13), minutes: 30)
        let events = [allDay, timed, tomorrow]

        XCTAssertEqual(CalendarGrid.allDay(events, on: day, calendar: calendar).map(\.title), ["Offsite"])
        XCTAssertEqual(CalendarGrid.timed(events, on: day, calendar: calendar).map(\.title), ["Standup"])
    }

    // MARK: Month grid

    func testTheMonthGridShowsWholeWeeksAroundTheMonth() throws {
        let days = CalendarMonthLayout.days(showing: try date(2026, 11, 12), calendar: calendar)
        XCTAssertEqual(days.count % 7, 0)
        XCTAssertTrue(days.contains(try date(2026, 11, 1)))
        XCTAssertTrue(days.contains(try date(2026, 11, 30)))
        XCTAssertEqual(calendar.component(.weekday, from: try XCTUnwrap(days.first)), calendar.firstWeekday)
    }

    func testWeekdayLettersStartOnTheCalendarsFirstWeekday() {
        var monday = calendar
        monday.firstWeekday = 2
        XCTAssertEqual(CalendarMonthLayout.weekdaySymbols(calendar: calendar).map(\.element).count, 7)
        XCTAssertEqual(
            CalendarMonthLayout.weekdaySymbols(calendar: monday).first?.element,
            monday.veryShortStandaloneWeekdaySymbols[1])
    }

    // MARK: Event text

    func testAnEventsTimeAndSpokenLabelComeFromTheEvent() throws {
        let allDay = event("Offsite", start: try date(2026, 11, 26), minutes: 24 * 60, allDay: true)
        XCTAssertEqual(AgendaTime.start(of: allDay), "All day")
        XCTAssertNil(AgendaTime.end(of: allDay))
        XCTAssertEqual(AgendaTime.range(of: allDay), "All day")

        let standup = event("Standup", start: try date(2026, 11, 26, 9, 30), minutes: 15, location: "Zoom")
        XCTAssertTrue(AgendaTime.range(of: standup).contains(" – "))
        let spoken = AgendaTime.spoken(standup)
        XCTAssertTrue(spoken.hasPrefix("Standup, "))
        XCTAssertTrue(spoken.contains("Zoom"))
        XCTAssertTrue(spoken.hasSuffix("Work calendar"))
        XCTAssertNil(AgendaTime.location(of: event("No room", start: standup.start, minutes: 5, location: "")))
        XCTAssertTrue(AgendaTime.tooltip(standup, editable: true).hasPrefix("Standup\n"), "The whole title")
        XCTAssertFalse(AgendaTime.tooltip(standup, editable: false).contains("Double-click"))
    }
}
