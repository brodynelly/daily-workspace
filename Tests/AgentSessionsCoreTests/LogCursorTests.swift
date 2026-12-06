import Darwin
import XCTest

@testable import AgentSessionsCore

final class LogCursorTests: XCTestCase {
    private var workspace: TempWorkspace!

    override func setUpWithError() throws { workspace = try TempWorkspace() }

    override func tearDown() { workspace = nil }

    private func read(
        _ url: URL, from offset: Int64, maxBytes: Int64 = .max, chunkSize: Int = 1 << 20,
        accept: (String) -> Bool = { _ in true }
    ) throws -> (lines: [String], end: Int64) {
        var lines: [String] = []
        let end = try LogCursor.readLines(path: url.path, from: offset, maxBytes: maxBytes, chunkSize: chunkSize) {
            let line = String(data: $0, encoding: .utf8) ?? "<not UTF-8>"
            lines.append(line)
            return accept(line)
        }
        return (lines, end)
    }

    /// What a scan stores after reading a file up to `offset`.
    private func state(_ url: URL, offset: Int64, parserVersion: Int = 1) throws -> LogFileState {
        let identity = try XCTUnwrap(FileIdentity.of(path: url.path))
        let head = try XCTUnwrap(LogCursor.headHash(path: url.path, length: Int(min(4096, offset))))
        return LogFileState(
            agent: .claude, format: "test", path: url.path, identity: identity, offset: offset, headHash: head,
            parserVersion: parserVersion, lastScanMs: 0)
    }

    private func resume(_ previous: LogFileState, _ url: URL, parserVersion: Int = 1) throws -> Int64 {
        let identity = try XCTUnwrap(FileIdentity.of(path: url.path))
        return LogCursor.resumeOffset(
            previous: previous, identity: identity, path: url.path, parserVersion: parserVersion)
    }

    func testPartialLastLineIsLeftForTheNextRead() throws {
        let url = try workspace.write("log.jsonl", lines: ["one", "two"])
        try workspace.append("log.jsonl", text: "thr")
        let first = try read(url, from: 0)
        XCTAssertEqual(first.lines, ["one", "two"])
        XCTAssertEqual(first.end, 8)

        try workspace.append("log.jsonl", text: "ee\n")
        let second = try read(url, from: first.end)
        XCTAssertEqual(second.lines, ["three"])
        XCTAssertEqual(second.end, 14)
    }

    func testLinesSpanningChunksAreJoinedAndEmptyLinesSkipped() throws {
        let url = try workspace.write("log.jsonl", lines: ["alpha", "", "beta-gamma"])
        let result = try read(url, from: 0, chunkSize: 3)
        XCTAssertEqual(result.lines, ["alpha", "beta-gamma"])
        XCTAssertEqual(result.end, 18)
    }

    func testResumesAtTheStoredOffsetWhenTheFileOnlyGrew() throws {
        let url = try workspace.write("log.jsonl", lines: ["one", "two"])
        let previous = try state(url, offset: 8)
        try workspace.append("log.jsonl", lines: ["three"])
        let offset = try resume(previous, url)
        XCTAssertEqual(offset, 8)
        XCTAssertEqual(try read(url, from: offset).lines, ["three"])
    }

    func testShrunkFileRestartsFromZero() throws {
        let url = try workspace.write("log.jsonl", lines: ["one", "two", "three"])
        let previous = try state(url, offset: 14)
        let handle = try FileHandle(forWritingTo: url)
        try handle.truncate(atOffset: 8)
        try handle.close()
        XCTAssertEqual(try resume(previous, url), 0)
    }

    func testReplacedFileWithTheSameSizeRestarts() throws {
        let url = try workspace.write("log.jsonl", lines: ["one", "two"])
        let previous = try state(url, offset: 8)
        let replacement = try workspace.write("log.jsonl.new", lines: ["one", "two"])
        XCTAssertEqual(rename(replacement.path, url.path), 0)
        let identity = try XCTUnwrap(FileIdentity.of(path: url.path))
        XCTAssertNotEqual(identity.inode, previous.identity.inode)
        XCTAssertEqual(identity.size, previous.identity.size)
        XCTAssertEqual(try resume(previous, url), 0)
    }

    func testChangedFirstBytesRestart() throws {
        let url = try workspace.write("log.jsonl", lines: ["one", "two"])
        let previous = try state(url, offset: 8)
        let handle = try FileHandle(forWritingTo: url)
        try handle.write(contentsOf: Data("ONE".utf8))
        try handle.close()
        try workspace.append("log.jsonl", lines: ["three"])
        XCTAssertEqual(FileIdentity.of(path: url.path)?.inode, previous.identity.inode)
        XCTAssertEqual(try resume(previous, url), 0)
    }

    func testParserVersionBumpRestarts() throws {
        let url = try workspace.write("log.jsonl", lines: ["one", "two"])
        let previous = try state(url, offset: 8, parserVersion: 1)
        XCTAssertEqual(try resume(previous, url, parserVersion: 1), 8)
        XCTAssertEqual(try resume(previous, url, parserVersion: 2), 0)
    }

    func testNoPreviousStateStartsAtZero() throws {
        let url = try workspace.write("log.jsonl", lines: ["one"])
        let identity = try XCTUnwrap(FileIdentity.of(path: url.path))
        XCTAssertEqual(LogCursor.resumeOffset(previous: nil, identity: identity, path: url.path, parserVersion: 1), 0)
    }

    func testMaxBytesStopsAtALineBoundaryAndTheRestFollows() throws {
        let lines = (1...6).map { String(format: "line-%04d", $0) }
        let url = try workspace.write("log.jsonl", lines: lines)
        let first = try read(url, from: 0, maxBytes: 25)
        XCTAssertEqual(first.lines, Array(lines[0..<3]))
        XCTAssertEqual(first.end, 30)
        let second = try read(url, from: first.end, maxBytes: 25)
        XCTAssertEqual(second.lines, Array(lines[3..<6]))
        XCTAssertEqual(second.end, 60)
    }

    func testInteractiveBudgetLeavesOverlongLineForTheUnlimitedScan() throws {
        let long = String(repeating: "x", count: 128)
        let url = try workspace.write("log.jsonl", lines: ["short", long, "next"])
        var lines: [String] = []
        let end = try LogCursor.readLines(
            path: url.path, from: 0, maxBytes: 32, chunkSize: 8, deadlineNanoseconds: UInt64.max
        ) { line in
            // swiftlint:disable:next optional_data_string_conversion
            lines.append(String(decoding: line, as: UTF8.self))
            return true
        }
        XCTAssertEqual(lines, ["short"])
        XCTAssertEqual(end, 6)
        XCTAssertEqual(try read(url, from: end, chunkSize: 8).lines, [long, "next"])
    }

    func testExpiredDeadlineStopsBeforeTheFirstLine() throws {
        let url = try workspace.write("log.jsonl", lines: ["one"])
        let end = try LogCursor.readLines(path: url.path, from: 0, maxBytes: 20, deadlineNanoseconds: 0) { _ in
            XCTFail("an expired scan must not parse input")
            return true
        }
        XCTAssertEqual(end, 0)
    }

    func testDeclinedLineIsNotConsumed() throws {
        let url = try workspace.write("log.jsonl", lines: ["one", "two", "three"])
        let first = try read(url, from: 0) { $0 != "two" }
        XCTAssertEqual(first.lines, ["one", "two"])
        XCTAssertEqual(first.end, 4)
        let second = try read(url, from: first.end)
        XCTAssertEqual(second.lines, ["two", "three"])
        XCTAssertEqual(second.end, 14)
    }

    func testDecliningTheFirstLineConsumesNothing() throws {
        let url = try workspace.write("log.jsonl", lines: ["one", "two"])
        let result = try read(url, from: 0) { _ in false }
        XCTAssertEqual(result.lines, ["one"])
        XCTAssertEqual(result.end, 0)
    }

    func testUnlimitedBudgetFromANonZeroOffsetDoesNotOverflow() throws {
        let url = try workspace.write("log.jsonl", lines: ["one", "two", "three"])
        let result = try read(url, from: 4, maxBytes: .max)
        XCTAssertEqual(result.lines, ["two", "three"])
        XCTAssertEqual(result.end, 14)
        XCTAssertEqual(try read(url, from: 14, maxBytes: .max).end, 14)
    }

    func testMissingFileThrows() {
        XCTAssertThrowsError(
            try LogCursor.readLines(path: workspace.url("missing.jsonl").path, from: 0, maxBytes: .max) { _ in true })
    }

    func testHeadHashCoversExactlyTheRequestedPrefix() throws {
        let url = try workspace.write("log.jsonl", lines: ["one", "two"])
        let four = try XCTUnwrap(LogCursor.headHash(path: url.path, length: 4))
        XCTAssertTrue(four.hasPrefix("4:"))
        XCTAssertNotEqual(LogCursor.headHash(path: url.path, length: 8), four)
        XCTAssertNil(LogCursor.headHash(path: url.path, length: 9), "a prefix longer than the file has no hash")
    }
}
