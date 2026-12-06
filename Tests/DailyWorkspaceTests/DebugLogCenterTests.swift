import DailyCore
import Foundation
import XCTest

@testable import DailyWorkspace

@MainActor
final class DebugLogCenterTests: XCTestCase {
    /// Every `Log` line reaches the Debug Log, with private values already gone.
    func testLoggedLinesReachTheWindowWithPrivateValuesRemoved() throws {
        let marker = "debug-log-test-\(UUID().uuidString.prefix(8))"
        Log.luuna.error(
            "\(marker, privacy: .public) failed: \(marker + "-secret") \(marker + "-hash", privacy: .private(mask: .hash)) code \(42)"
        )
        let entry = try XCTUnwrap(Log.buffer.entries.last { $0.message.contains(marker) })
        XCTAssertEqual(entry.level, .error)
        XCTAssertEqual(entry.category, "luuna")
        XCTAssertEqual(entry.message, "\(marker) failed: <private> <private> code 42")
    }

    func testTheCenterShowsNewLinesAndWritesOnlyLinesAfterTheFileIsTurnedOn() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let buffer = DebugLogBuffer()
        let file = DebugLogFile(url: folder.appendingPathComponent("logs/debug.log"))
        let center = DebugLogCenter(buffer: buffer, file: file)
        buffer.append(date: Date(), level: .info, category: "app", message: "before")
        center.refresh()
        XCTAssertEqual(center.entries.map(\.message), ["before"])

        center.setWritesFile(true)
        buffer.append(date: Date(), level: .error, category: "luuna", message: "after LUUNA_API_TOKEN=abc")
        center.refresh()
        center.setWritesFile(false)
        var written = ""
        for _ in 0..<50 where !written.contains("after") {
            try await Task.sleep(for: .milliseconds(20))
            written = (try? String(contentsOf: file.url, encoding: .utf8)) ?? ""
        }
        XCTAssertTrue(written.contains("ERROR [luuna] after LUUNA_API_TOKEN=<redacted>"), written)
        XCTAssertFalse(written.contains("before"))
        center.clear()
        XCTAssertEqual(center.entries, [])
        XCTAssertEqual(buffer.entries, [])
    }

    func testFileKeepsConsecutiveBatchesInOrder() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let buffer = DebugLogBuffer()
        let file = DebugLogFile(url: folder.appendingPathComponent("logs/debug.log"))
        let center = DebugLogCenter(buffer: buffer, file: file)
        center.setWritesFile(true)

        for index in 0..<20 {
            buffer.append(date: Date(), level: .info, category: "app", message: "ordered-batch-\(index)")
            center.refresh()
        }
        center.setWritesFile(false)

        var lines: [String] = []
        for _ in 0..<50 where lines.count < 20 {
            try await Task.sleep(for: .milliseconds(20))
            let written = (try? String(contentsOf: file.url, encoding: .utf8)) ?? ""
            lines = written.split(separator: "\n").map(String.init)
        }
        XCTAssertEqual(
            lines.compactMap { $0.components(separatedBy: "ordered-batch-").last },
            (0..<20).map(String.init))
    }

    func testTheFilterKeepsLevelCategoryAndText() {
        let date = Date()
        let entries = [
            DebugLogEntry(id: 1, date: date, level: .info, category: "luuna", message: "lu health: exit 0"),
            DebugLogEntry(id: 2, date: date, level: .error, category: "luuna", message: "lu home: no exit"),
            DebugLogEntry(id: 3, date: date, level: .error, category: "vault", message: "Save failed"),
        ]
        XCTAssertEqual(DebugLogFilter(minimum: .error, category: nil, query: "").apply(entries).map(\.id), [2, 3])
        XCTAssertEqual(DebugLogFilter(minimum: .debug, category: "luuna", query: "").apply(entries).map(\.id), [1, 2])
        XCTAssertEqual(DebugLogFilter(minimum: .debug, category: nil, query: "HOME").apply(entries).map(\.id), [2])
    }

    func testLuunaCallsAreLoggedByCommandWordOnly() {
        XCTAssertEqual(
            LuunaCLIReader.callSummary("health", exitStatus: 0, elapsed: .milliseconds(84), failure: nil),
            "lu health: exit 0 in 84 ms")
        XCTAssertEqual(
            LuunaCLIReader.callSummary(
                "home", exitStatus: nil, elapsed: .seconds(10), failure: .unavailable(.timedOut)),
            "lu home: no exit (timed out) in 10000 ms")
        XCTAssertEqual(
            LuunaCLIReader.callSummary("projects", exitStatus: 1, elapsed: .milliseconds(5), failure: .unauthorized),
            "lu projects: exit 1 (unauthorized) in 5 ms")
    }
}
