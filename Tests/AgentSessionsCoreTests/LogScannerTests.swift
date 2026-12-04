import XCTest

@testable import AgentSessionsCore

/// Discovery, path checks and budgets around the parsers.
final class LogScannerTests: XCTestCase {
    private var workspace: TempWorkspace!

    override func setUpWithError() throws { workspace = try TempWorkspace() }

    override func tearDown() { workspace = nil }

    private func scanner(_ paths: AgentPaths? = nil) throws -> LogScanner {
        let paths = paths ?? workspace.paths
        return LogScanner(store: try AgentStore(paths: paths), paths: paths, clock: { fixtureBaseMs })
    }

    private func keys(_ paths: AgentPaths? = nil) throws -> [String] {
        try AgentStoreReader(paths: paths ?? workspace.paths).usage(fromMs: 0).map(\.responseKey).sorted()
    }

    func testHookCatchUpReadsOnlyTranscriptsInsideTheAgentsOwnFolder() throws {
        let inside = try workspace.write(".claude/projects/-w/S.jsonl", lines: [Fixture.claude()])
        let outside = try workspace.write("elsewhere/S.jsonl", lines: [Fixture.claude(message: "msg_outside")])
        try workspace.write(".claude/projects-other/S.jsonl", lines: [Fixture.claude(message: "msg_sibling")])
        let scanner = try scanner()
        let refused = [
            outside.path, workspace.url(".claude/projects/-w/../../elsewhere/S.jsonl").path,
            workspace.url(".claude/projects-other/S.jsonl").path, inside.path + ".bak", "relative/S.jsonl",
        ]
        for path in refused {
            XCTAssertEqual(scanner.scan(transcript: path, agent: .claude, budget: .unlimited).filesSeen, 0, path)
        }
        for agent in [AgentKind.codex, .opencode] {
            XCTAssertEqual(scanner.scan(transcript: inside.path, agent: agent, budget: .unlimited).filesSeen, 0)
        }
        XCTAssertEqual(try keys(), [])

        let report = scanner.scan(transcript: inside.path, agent: .claude, budget: .hook())
        XCTAssertEqual(report.errors, [])
        XCTAssertEqual(report.inserted, 1)
        XCTAssertEqual(try keys(), ["msg:msg_1"])
        XCTAssertEqual(scanner.scan(transcript: inside.path, agent: .claude, budget: .hook()).filesUnchanged, 1)
    }

    func testSymlinkedLogIsNeverFollowed() throws {
        let target = try workspace.write("elsewhere/secret.jsonl", lines: [Fixture.claude(message: "msg_secret")])
        let link = workspace.url(".claude/projects/-w/link.jsonl")
        try FileManager.default.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        let scanner = try scanner()
        XCTAssertEqual(scanner.scan(transcript: link.path, agent: .claude, budget: .unlimited).filesRead, 0)
        XCTAssertEqual(scanner.scan(agents: [.claude]).filesRead, 0)
        XCTAssertEqual(try keys(), [])
    }

    func testByteBudgetResumesToTheSameRowsAsOneUnlimitedScan() throws {
        let claude = (0..<30).map { Fixture.claude(message: "msg_\($0)", at: fixtureBaseMs + Int64($0)) }
        try workspace.write(".claude/projects/-w/S.jsonl", lines: claude)
        let totals = (1...6).map { Fixture.codexUsage(input: 100 * $0, cached: 10 * $0, output: 7 * $0, reasoning: $0) }
        try workspace.write(
            ".codex/sessions/2026/11/26/rollout-legacy.jsonl",
            lines: [Fixture.codexMeta(session: "L"), Fixture.codexTurn("t1", model: "gpt-5.5")]
                + totals.enumerated().map { Fixture.codexTokenCount(total: $1, at: fixtureBaseMs + Int64($0)) })

        let budgeted = try scanner()
        var passes = 0
        while passes < 200 {
            passes += 1
            let report = budgeted.scan(budget: ScanBudget(maxBytesPerFile: 700))
            XCTAssertEqual(report.errors, [])
            if report.bytesRead == 0 { break }
        }
        XCTAssertGreaterThan(passes, 5, "the budget really split the files")

        let whole = workspace.paths(state: "whole")
        XCTAssertEqual(try scanner(whole).scan().errors, [])
        XCTAssertEqual(try keys(), try keys(whole))
        XCTAssertEqual(
            try AgentStoreReader(paths: workspace.paths).usage(fromMs: 0).sorted { $0.responseKey < $1.responseKey },
            try AgentStoreReader(paths: whole).usage(fromMs: 0).sorted { $0.responseKey < $1.responseKey })
    }

    func testSubThreadRolloutNeverRenamesTheSessionsModel() throws {
        let usage = Fixture.codexUsage(input: 100, cached: 0, output: 10, reasoning: 0)
        try workspace.write(
            ".codex/sessions/2026/11/26/rollout-a-root.jsonl",
            lines: [
                Fixture.codexMeta(session: "S"), Fixture.codexTurn("t1", model: "gpt-6.1-sol"),
                Fixture.codexRecord(response: "r1", turn: "t1", session: "S", usage: usage),
            ])
        try workspace.write(
            ".codex/sessions/2026/11/26/rollout-b-worker.jsonl",
            lines: [
                Fixture.codexMeta(session: "S", thread: "W"), Fixture.codexTurn("w1", model: "gpt-6.1-terra"),
                Fixture.codexRecord(response: "r2", turn: "w1", session: "S", thread: "W", usage: usage),
            ])
        XCTAssertEqual(try scanner().scan(agents: [.codex]).inserted, 2)
        let reader = try workspace.reader()
        XCTAssertEqual(try reader.session(.codex, "S")?.model, "gpt-6.1-sol")
        XCTAssertEqual(try reader.sessions(updatedSince: 0).map(\.sessionID), ["S"])
        let worker = try XCTUnwrap(try reader.usage(fromMs: 0).first { $0.responseKey == "resp:r2" })
        XCTAssertEqual(worker.model, "gpt-6.1-terra")
        XCTAssertTrue(worker.isSidechain)
    }

    func testCompressedArchivedRolloutIsReadOnceWhole() throws {
        guard let zstd = ZstdReader.candidates.first(where: FileManager.default.isExecutableFile(atPath:)) else {
            throw XCTSkip("zstd is not installed")
        }
        let usage = Fixture.codexUsage(input: 100, cached: 40, output: 10, reasoning: 2)
        let source = workspace.root.appendingPathComponent("rollout-z.jsonl")
        try Data(
            [
                Fixture.codexMeta(session: "Z"), Fixture.codexTurn("t1", model: "gpt-6.1-sol"),
                Fixture.codexRecord(response: "rz", turn: "t1", session: "Z", usage: usage),
            ].map { $0 + "\n" }.joined().utf8
        ).write(to: source)
        let archived = workspace.url(".codex/archived_sessions/rollout-z.jsonl.zst")
        try FileManager.default.createDirectory(
            at: archived.deletingLastPathComponent(), withIntermediateDirectories: true)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: zstd)
        process.arguments = ["-q", "-o", archived.path, "--", source.path]
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)

        let scanner = try scanner()
        let first = scanner.scan(agents: [.codex])
        XCTAssertEqual(first.errors, [])
        XCTAssertEqual(first.inserted, 1)
        // Discovery may report the temp folder as /private/var, so match the file by name.
        let state = try workspace.store().allLogFiles().values.first { $0.path.hasSuffix("/rollout-z.jsonl.zst") }
        XCTAssertEqual(state?.format, "codex-rollout+zst")
        XCTAssertEqual(state?.offset, state?.identity.size)
        let second = scanner.scan(agents: [.codex])
        XCTAssertEqual(second.filesUnchanged, 1)
        XCTAssertEqual(second.inserted, 0)
        XCTAssertEqual(try keys(), ["resp:rz"])
    }

    func testOpenCodeScanPagesPastOneBatch() throws {
        let openCode = try OpenCodeFixture(at: workspace.paths.openCodeDatabase)
        let start: Int64 = 1_795_667_000_000
        try openCode.connection.transaction {
            for index in 0..<5_003 {
                try openCode.message(
                    "m\(index)", session: "ses", created: start + Int64(index), updated: start + Int64(index),
                    data: OpenCodeFixture.assistant())
            }
        }
        let report = try scanner().scan(agents: [.opencode])
        XCTAssertEqual(report.errors, [])
        XCTAssertEqual(try workspace.reader().usage(fromMs: 0).count, 5_003)
        XCTAssertEqual(try workspace.store().cursor(OpenCodeDatabaseReader.cursorSource), "\(start + 5_002):m5002")
    }
}
