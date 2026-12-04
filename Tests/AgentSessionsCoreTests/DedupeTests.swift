import XCTest

@testable import AgentSessionsCore

/// Every response counts once, however many lines, files, sessions or scans it appears in.
final class DedupeTests: XCTestCase {
    private var workspace: TempWorkspace!

    private let claudeLog = ".claude/projects/-w/S.jsonl"
    private let codexLegacyLog = ".codex/sessions/2026/11/26/rollout-legacy.jsonl"
    private let codexLog = ".codex/sessions/2026/11/26/rollout-records.jsonl"
    private let piLog = ".pi/agent/sessions/--w--/P.jsonl"
    private let ompLog = ".omp/agent/sessions/--w--/O.jsonl"

    override func setUpWithError() throws { workspace = try TempWorkspace() }

    override func tearDown() { workspace = nil }

    @discardableResult
    private func scan(_ paths: AgentPaths? = nil, agents: Set<AgentKind> = Set(AgentKind.allCases)) throws -> ScanReport
    {
        let paths = paths ?? workspace.paths
        let scanner = LogScanner(
            store: try AgentStore(paths: paths), paths: paths, clock: { fixtureBaseMs + 86_400_000 })
        let report = scanner.scan(agents: agents)
        XCTAssertEqual(report.errors, [])
        return report
    }

    private func usage(_ paths: AgentPaths? = nil) throws -> [UsageRecord] {
        try AgentStoreReader(paths: paths ?? workspace.paths).usage(fromMs: 0).sorted {
            ($0.agent.rawValue, $0.responseKey) < ($1.agent.rawValue, $1.responseKey)
        }
    }

    private func sessions(_ paths: AgentPaths? = nil) throws -> [StoredSession] {
        try AgentStoreReader(paths: paths ?? workspace.paths).sessions(updatedSince: 0).sorted {
            ($0.agent.rawValue, $0.sessionID) < ($1.agent.rawValue, $1.sessionID)
        }
    }

    func testRepeatedLinesOfOneResponseCountOnce() throws {
        try workspace.write(
            claudeLog,
            lines: [
                Fixture.claude(message: "msg_1", text: "thinking"),
                Fixture.claude(message: "msg_1", text: "reply"),
                Fixture.claude(message: "msg_1", text: "tool call"),
            ])
        let report = try scan()
        XCTAssertEqual(report.records, 3)
        XCTAssertEqual(report.inserted, 1)
        let records = try usage()
        XCTAssertEqual(records.count, 1)
        XCTAssertEqual(
            totalUsage(records),
            TokenUsage(input: 10, cacheRead: 100, cacheWriteShort: 20, cacheWriteLong: 30, output: 7, reasoning: 3))
    }

    func testForkedCopyCountsOnceForTheFirstSessionScanned() throws {
        try workspace.write(
            ".claude/projects/-w/a-original.jsonl",
            lines: [
                Fixture.claude(session: "original", message: "msg_1"),
                Fixture.claude(session: "original", message: "msg_2", at: fixtureBaseMs + 1000),
            ])
        try workspace.write(
            ".claude/projects/-w/b-fork.jsonl",
            lines: [
                Fixture.claude(session: "fork", message: "msg_1"),
                Fixture.claude(session: "fork", message: "msg_2", at: fixtureBaseMs + 1000),
                Fixture.claude(session: "fork", message: "msg_3", at: fixtureBaseMs + 2000),
            ])
        XCTAssertEqual(try scan(agents: [.claude]).inserted, 3)
        let owners = Dictionary(uniqueKeysWithValues: try usage().map { ($0.responseKey, $0.sessionID) })
        XCTAssertEqual(owners, ["msg:msg_1": "original", "msg:msg_2": "original", "msg:msg_3": "fork"])

        // The fork growing later still never takes over the copied responses.
        try workspace.append(
            ".claude/projects/-w/b-fork.jsonl", lines: [Fixture.claude(session: "fork", message: "msg_1")])
        XCTAssertEqual(try scan(agents: [.claude]).inserted, 0)
        XCTAssertEqual(try usage().first { $0.responseKey == "msg:msg_1" }?.sessionID, "original")
    }

    func testSubagentUsageBelongsToTheParentSession() throws {
        try workspace.write(
            ".claude/projects/-w/parent.jsonl", lines: [Fixture.claude(session: "parent", message: "msg_main")])
        try workspace.write(
            ".claude/projects/-w/parent/subagents/agent-a1.jsonl",
            lines: [Fixture.claude(session: "parent", message: "msg_sub", subagent: "a1")])
        try scan(agents: [.claude])
        let records = try usage()
        XCTAssertEqual(records.map(\.sessionID), ["parent", "parent"])
        let sub = try XCTUnwrap(records.first { $0.responseKey == "msg:msg_sub" })
        XCTAssertTrue(sub.isSidechain)
        XCTAssertEqual(sub.subagentID, "a1")
        let main = try XCTUnwrap(records.first { $0.responseKey == "msg:msg_main" })
        XCTAssertFalse(main.isSidechain)

        let stored = try sessions()
        XCTAssertEqual(stored.map(\.sessionID), ["parent"])
        XCTAssertEqual(stored.first?.transcriptPath?.hasSuffix("/-w/parent.jsonl"), true)
    }

    func testRescanningEverythingInsertsNothing() throws {
        try writeStepOne()
        try writeStepTwo()
        try writeStepThree()
        let first = try scan()
        XCTAssertEqual(first.inserted, 15)
        let second = try scan()
        XCTAssertEqual(second.inserted, 0)
        XCTAssertEqual(second.bytesRead, 0)
        XCTAssertEqual(second.filesSeen, 6)
        XCTAssertEqual(second.filesUnchanged, 6)
        XCTAssertEqual(second.conflicts, 0)
    }

    func testRebuildIntoAFreshStateDirectoryMatchesTheIncrementalStore() throws {
        try writeStepOne()
        try scan()
        try writeStepTwo()
        try scan()
        try writeStepThree()
        try scan()

        let rebuilt = workspace.paths(state: "rebuilt")
        try scan(rebuilt)

        let incremental = try usage()
        let fresh = try usage(rebuilt)
        XCTAssertEqual(incremental.count, 15)
        XCTAssertEqual(incremental, fresh)
        XCTAssertEqual(totalUsage(incremental), totalUsage(fresh))
        XCTAssertEqual(try sessions(), try sessions(rebuilt))
        XCTAssertEqual(
            try AgentStoreReader(paths: workspace.paths).rateLimits(), try AgentStoreReader(paths: rebuilt).rateLimits()
        )
        let legacy = incremental.filter { $0.responseKey.hasPrefix("tc:") }
        XCTAssertEqual(totalUsage(legacy), TokenUsage(input: 300, cacheRead: 200, output: 60, reasoning: 15))
    }

    // MARK: Fixture logs written in three steps

    private let legacy = [
        Fixture.codexUsage(input: 100, cached: 40, output: 10, reasoning: 4),
        Fixture.codexUsage(input: 250, cached: 100, output: 30, reasoning: 10),
        Fixture.codexUsage(input: 500, cached: 200, output: 60, reasoning: 15),
    ]
    private let recordUsage = Fixture.codexUsage(input: 1000, cached: 600, cacheWrite: 100, output: 50, reasoning: 20)

    private func writeStepOne() throws {
        try workspace.write(
            claudeLog, lines: [Fixture.claude(message: "msg_1"), Fixture.claude(message: "msg_1", text: "again")])
        // A line still being written when the first scan runs.
        try workspace.append(
            claudeLog, text: String(Fixture.claude(message: "msg_2", at: fixtureBaseMs + 10).prefix(60)))
        try workspace.write(
            codexLegacyLog,
            lines: [
                Fixture.codexMeta(session: "L"), Fixture.codexTurn("t1", model: "gpt-5.5"),
                Fixture.codexTokenCount(total: legacy[0], at: fixtureBaseMs + 1),
            ])
        try workspace.write(
            codexLog,
            lines: [
                Fixture.codexMeta(session: "C"), Fixture.codexTurn("t1", model: "gpt-6.1-sol"),
                Fixture.codexRecord(response: "r1", turn: "t1", session: "C", usage: recordUsage),
                Fixture.codexTokenCount(total: recordUsage, at: fixtureBaseMs + 2),
            ])
        try workspace.write(piLog, lines: [Fixture.piHeader(), Fixture.piMessage(entry: "e1", response: "r1")])
        try workspace.write(
            ompLog, lines: [Fixture.piHeader(session: "O"), Fixture.piMessage(entry: "e1", response: "o1")])
    }

    private func writeStepTwo() throws {
        let rest = Fixture.claude(message: "msg_2", at: fixtureBaseMs + 10).dropFirst(60)
        try workspace.append(claudeLog, text: String(rest) + "\n")
        try workspace.append(claudeLog, lines: [Fixture.claude(message: "msg_2", at: fixtureBaseMs + 10)])
        try workspace.append(codexLegacyLog, lines: [Fixture.codexTokenCount(total: legacy[1], at: fixtureBaseMs + 3)])
        try workspace.append(
            codexLog,
            lines: [
                Fixture.codexTurn("t2", model: "gpt-6.2-astra"),
                Fixture.codexRecord(
                    response: "r2", turn: "t2", session: "C", usage: recordUsage, at: fixtureBaseMs + 4),
                Fixture.codexTokenCount(total: recordUsage, at: fixtureBaseMs + 5),
            ])
        try workspace.append(
            piLog,
            lines: [
                Fixture.piMessage(entry: "e2", response: "r2", at: fixtureBaseMs + 20),
                Fixture.piMessage(entry: "e3", response: nil, at: fixtureBaseMs + 30),
            ])
    }

    private func writeStepThree() throws {
        try workspace.append(claudeLog, lines: [Fixture.claude(message: "msg_3", at: fixtureBaseMs + 40)])
        try workspace.write(
            ".claude/projects/-w/T.jsonl",
            lines: [Fixture.claude(session: "T", message: "msg_1"), Fixture.claude(session: "T", message: "msg_t")])
        try workspace.append(codexLegacyLog, lines: [Fixture.codexTokenCount(total: legacy[2], at: fixtureBaseMs + 6)])
        try workspace.append(
            ompLog,
            lines: [
                Fixture.ompModelUsage(entry: "m1", at: fixtureBaseMs + 50),
                Fixture.piMessage(entry: "e2", response: "o2", model: "gpt-6.2-sol", at: fixtureBaseMs + 60),
            ])
    }
}
