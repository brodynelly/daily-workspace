import XCTest

@testable import AgentSessionsCore

final class ClaudeRegistryTests: XCTestCase {
    private var workspace: TempWorkspace!
    private var directory: URL { workspace.paths.claudeRegistry }

    override func setUpWithError() throws { workspace = try TempWorkspace() }

    override func tearDown() { workspace = nil }

    private func entryJSON(pid: Int, session: String = "S", extra: [String: Any] = [:]) -> String {
        let object: [String: Any] = [
            "pid": pid, "sessionId": session, "cwd": "/w", "entrypoint": "cli", "kind": "interactive",
            "status": "busy", "procStart": "Thu Nov 26 08:25:29 2026", "statusUpdatedAt": 1_795_681_600_000,
            "updatedAt": 1_795_681_601_000, "name": "fix the build",
        ]
        return Fixture.json(object.merging(extra) { $1 })
    }

    private func put(_ name: String, _ text: String) throws {
        try workspace.write(".claude/sessions/\(name)", lines: [text])
    }

    private func parse(_ extra: [String: Any]) -> ClaudeRegistryEntry? {
        ClaudeRegistry.parse(Data(entryJSON(pid: 7, extra: extra).utf8), fileName: "7.json")
    }

    func testParsesAnEntryWithItsUTCProcessStart() throws {
        try put("4242.json", entryJSON(pid: 4242))
        let entries = ClaudeRegistry.read(directory: directory)
        XCTAssertEqual(entries.count, 1)
        let entry = try XCTUnwrap(entries.first)
        XCTAssertEqual(entry.pid, 4242)
        XCTAssertEqual(entry.sessionID, "S")
        XCTAssertEqual(entry.cwd, "/w")
        XCTAssertEqual(entry.entrypoint, "cli")
        XCTAssertEqual(entry.kind, "interactive")
        XCTAssertEqual(entry.status, "busy")
        XCTAssertNil(entry.waitingFor)
        XCTAssertEqual(entry.statusUpdatedMs, 1_795_681_600_000)
        XCTAssertEqual(entry.updatedMs, 1_795_681_601_000)
        XCTAssertEqual(entry.name, "fix the build")
        XCTAssertEqual(entry.state, .running)
        XCTAssertEqual(entry.surface, .unknown)

        let expected = try XCTUnwrap(Timestamp.milliseconds(iso: "2026-11-26T08:25:29Z")) * 1000
        XCTAssertEqual(entry.processStartMicros, expected)
        // Cross-check with a formatter pinned to UTC: the text carries no zone and is never local time.
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "EEE MMM d HH:mm:ss yyyy"
        let date = try XCTUnwrap(formatter.date(from: "Thu Nov 26 08:25:29 2026"))
        XCTAssertEqual(entry.processStartMicros, Int64(date.timeIntervalSince1970) * 1_000_000)
    }

    func testProcessStartParsing() throws {
        let padded = try XCTUnwrap(Timestamp.milliseconds(iso: "2026-11-05T08:25:29Z")) * 1000
        XCTAssertEqual(ClaudeRegistry.parseProcessStart("Thu Nov  5 08:25:29 2026"), padded, "ctime pads the day")
        let leap = try XCTUnwrap(Timestamp.milliseconds(iso: "2028-02-29T23:59:59Z")) * 1000
        XCTAssertEqual(ClaudeRegistry.parseProcessStart("Tue Feb 29 23:59:59 2028"), leap)
        let malformed = [
            "", "garbage", "Thu Foo 26 08:25:29 2026", "Thu Nov 26 25:00:00 2026", "Thu Nov 26 08:25 2026",
            "Thu Nov 32 08:25:29 2026", "2026-11-26T08:25:29Z", "Thu Nov 26 08:25:29",
        ]
        for text in malformed {
            XCTAssertNil(ClaudeRegistry.parseProcessStart(text), text)
        }
        XCTAssertNil(parse(["procStart": "yesterday"])?.processStartMicros)
        XCTAssertNotNil(parse(["procStart": "yesterday"]), "a bad start time does not drop the entry")
    }

    func testStateAndSurfaceFollowTheEntry() {
        XCTAssertEqual(parse(["status": "idle"])?.state, .idle)
        XCTAssertEqual(parse(["status": "busy", "waitingFor": "permission"])?.state, .attention)
        XCTAssertEqual(parse(["status": "idle", "waitingFor": "question"])?.waitingFor, "question")
        XCTAssertEqual(parse(["status": "starting"])?.state, .unknown)
        XCTAssertEqual(parse(["entrypoint": "claude-desktop"])?.surface, .claudeDesktop)
        XCTAssertEqual(parse(["entrypoint": "sdk-cli"])?.surface, .headless)
    }

    func testIgnoresKeyFilesMismatchedNamesAndForeignFiles() throws {
        try put("4242.json", entryJSON(pid: 4242))
        try put("4242.1a2b3c.key", entryJSON(pid: 4242, session: "from-key-file"))
        try put("5555.json", entryJSON(pid: 9999, session: "pid-mismatch"))
        try put("notes.json", entryJSON(pid: 1234, session: "not-a-pid-name"))
        try put("1.json", entryJSON(pid: 1, session: "launchd"))
        try put("6666.json", "{not json")
        try put("7777.json", entryJSON(pid: 7777, session: ""))
        try put("8888.json", entryJSON(pid: 8888, extra: ["pid": "8888"]))
        try put("12345678901.json", entryJSON(pid: 1_234_567_890, session: "too-long"))
        XCTAssertEqual(ClaudeRegistry.read(directory: directory).map(\.sessionID), ["S"])
    }

    func testOversizedEntryIsIgnored() throws {
        try put("4242.json", entryJSON(pid: 4242, extra: ["name": String(repeating: "x", count: 70 * 1024)]))
        try put("4343.json", entryJSON(pid: 4343, session: "small"))
        XCTAssertEqual(ClaudeRegistry.read(directory: directory).map(\.sessionID), ["small"])
    }

    func testSymlinkedEntryIsIgnored() throws {
        let target = try workspace.write("elsewhere/4242.json", lines: [entryJSON(pid: 4242)])
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: directory.appendingPathComponent("4242.json"), withDestinationURL: target)
        XCTAssertTrue(ClaudeRegistry.read(directory: directory).isEmpty)
    }

    func testMissingDirectoryReadsAsEmpty() {
        XCTAssertTrue(ClaudeRegistry.read(directory: directory).isEmpty)
    }

    func testEntryLookupBySession() throws {
        try put("2001.json", entryJSON(pid: 2001, session: "A"))
        try put("2002.json", entryJSON(pid: 2002, session: "B"))
        XCTAssertEqual(ClaudeRegistry.entry(sessionID: "B", in: directory)?.pid, 2002)
        XCTAssertNil(ClaudeRegistry.entry(sessionID: "C", in: directory))
    }
}
