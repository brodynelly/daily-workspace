import Foundation
import XCTest

@testable import DailyCore

final class DebugLogTests: XCTestCase {
    private let date = Date(timeIntervalSince1970: 1_800_000_000)

    func testTheRingKeepsTheNewestEntriesInOrder() {
        let buffer = DebugLogBuffer(capacity: 3)
        for index in 1...5 { buffer.append(date: date, level: .info, category: "luuna", message: "line \(index)") }

        XCTAssertEqual(buffer.entries.map(\.message), ["line 3", "line 4", "line 5"])
        XCTAssertEqual(buffer.entries.map(\.id), [3, 4, 5], "Ids keep increasing past the capacity")

        buffer.clear()
        XCTAssertEqual(buffer.entries, [])
        XCTAssertEqual(buffer.append(date: date, level: .error, category: "app", message: "after").id, 6)
        XCTAssertEqual(buffer.entries.map(\.message), ["after"])
    }

    func testTheRingBelowCapacityAndAtExactlyCapacity() {
        let buffer = DebugLogBuffer(capacity: 2)
        XCTAssertEqual(buffer.entries, [])
        buffer.append(date: date, level: .info, category: "a", message: "one")
        XCTAssertEqual(buffer.entries.map(\.message), ["one"])
        buffer.append(date: date, level: .info, category: "a", message: "two")
        XCTAssertEqual(buffer.entries.map(\.message), ["one", "two"])
    }

    func testEntriesAreRedactedWhenKept() {
        let buffer = DebugLogBuffer()
        let token = String(repeating: "ab12", count: 16)
        let entry = buffer.append(date: date, level: .error, category: "luuna", message: "LUUNA_API_TOKEN=\(token)")
        XCTAssertFalse(entry.message.contains(token))
        XCTAssertFalse(entry.line.contains(token))
    }

    func testRedactionRemovesCredentialsAndKeepsOrdinaryText() {
        let secret = "3bf254c7a68f00112233445566778899aabbccddeeff00112233445566778899"
        let cases: [(String, String)] = [
            ("LUUNA_API_TOKEN=\(secret)", "LUUNA_API_TOKEN=<redacted>"),
            ("env OPENAI_API_KEY='abc def' next", "env OPENAI_API_KEY=<redacted> next"),
            ("Authorization: Bearer abcdefgh12345678", "Authorization: Bearer <redacted>"),
            (#"{"token": "abc\"def", "status": "ok"}"#, #"{"token": "<redacted>", "status": "ok"}"#),
            ("key sk-ant-api03-abcdefghijklmnop end", "key <redacted> end"),
            ("hash \(secret) end", "hash <redacted> end"),
            ("password=hunter2", "password=<redacted>"),
        ]
        for (input, expected) in cases {
            XCTAssertEqual(DebugLogRedaction.redact(input), expected, input)
        }
        let ordinary =
            "lu health: exit 0 in 84 ms · Luuna read failed: unavailable(timedOut) · Keychain read failed, OSStatus -25308"
        XCTAssertEqual(DebugLogRedaction.redact(ordinary), ordinary)
        XCTAssertEqual(DebugLogRedaction.redact("Save failed: <private>"), "Save failed: <private>")
    }

    func testTheFileIsPrivateAndRotatesAtItsLimit() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = DebugLogFile(url: folder.appendingPathComponent("logs/debug.log"), maximumBytes: 32)

        try file.append(["first line of the log file"])
        try file.append(["second"])
        let attributes = try FileManager.default.attributesOfItem(atPath: file.url.path)
        XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o600)
        XCTAssertEqual(try String(contentsOf: file.url, encoding: .utf8), "first line of the log file\nsecond\n")

        try file.append(["third"])
        XCTAssertEqual(try String(contentsOf: file.url, encoding: .utf8), "third\n")
        XCTAssertEqual(
            try String(contentsOf: file.rotatedURL, encoding: .utf8), "first line of the log file\nsecond\n")
        try file.append(["fourth line pushes past the limit again"])
        try file.append(["fifth"])
        XCTAssertEqual(try String(contentsOf: file.url, encoding: .utf8), "fifth\n")
        XCTAssertFalse(
            try String(contentsOf: file.rotatedURL, encoding: .utf8).contains("first"), "Only one old file is kept")
    }
}
