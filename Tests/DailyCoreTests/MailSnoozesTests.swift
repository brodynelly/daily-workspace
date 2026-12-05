import XCTest

@testable import DailyCore

final class MailSnoozesTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    func testSnoozesHideUntilTheirTimeAndArePrunedAfter() {
        let snoozes = MailSnoozes(until: ["gmail:a": now.addingTimeInterval(60), "mail:b": now.addingTimeInterval(-1)])
        XCTAssertTrue(snoozes.hides("gmail:a", now: now))
        XCTAssertFalse(snoozes.hides("mail:b", now: now))
        XCTAssertFalse(snoozes.hides("gmail:c", now: now))
        XCTAssertEqual(snoozes.pruned(now: now).until.keys.sorted(), ["gmail:a"])
    }

    func testWakeTimesAreLaterTodayTomorrowMorningAndNextMonday() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "UTC"))
        let times = MailSnoozes.wakeTimes(now: now, calendar: calendar)
        XCTAssertEqual(times.count, 3)
        XCTAssertEqual(times[0], now.addingTimeInterval(3 * 60 * 60))
        XCTAssertEqual(calendar.component(.hour, from: times[1]), 8)
        XCTAssertEqual(calendar.component(.weekday, from: times[2]), 2)
        XCTAssertTrue(times.allSatisfy { $0 > now })
    }

    func testNextWeekEarlyOnAMondayIsTheFollowingMonday() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "UTC"))
        let monday = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 7, hour: 7)))
        let next = MailSnoozes.wakeTimes(now: monday, calendar: calendar)[2]
        XCTAssertEqual(calendar.dateComponents([.day, .hour], from: next), DateComponents(day: 14, hour: 8))
    }

    func testTomorrowMorningIsEightAcrossADaylightSavingChange() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let before = try XCTUnwrap(calendar.date(from: DateComponents(year: 2027, month: 3, day: 13, hour: 20)))
        let tomorrow = MailSnoozes.wakeTimes(now: before, calendar: calendar)[1]
        XCTAssertEqual(
            calendar.dateComponents([.day, .hour, .minute], from: tomorrow), DateComponents(day: 14, hour: 8, minute: 0)
        )
    }

    func testFileRoundTripsAndMovesAsideWhatItCannotRead() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = MailSnoozeFile(directory: WorkspaceDirectory(url: folder))
        XCTAssertEqual(try file.load(), MailSnoozes())
        let saved = MailSnoozes(until: ["gmail:a": now])
        try file.save(saved)
        XCTAssertEqual(try file.load(), saved)
        try Data("not json".utf8).write(to: file.url)
        XCTAssertEqual(try file.load(), MailSnoozes())
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        XCTAssertTrue(names.contains { $0.hasPrefix("mail-snoozes.corrupt-") })
    }
}
