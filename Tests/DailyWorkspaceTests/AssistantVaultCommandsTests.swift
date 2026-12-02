import DailyCore
import XCTest

@testable import DailyWorkspace

/// Records write requests and serves a fixed inbox folder and daily note.
private final class CommandsWorkspace: AgentWorkspace, @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [VaultChangeRequest] = []
    var requests: [VaultChangeRequest] { lock.withLock { recorded } }

    func propose(_ request: VaultChangeRequest, summary: String, run: AgentRunContext) async throws
        -> VaultChangeOutcome
    {
        lock.withLock { recorded.append(request) }
        return VaultChangeOutcome(
            changeID: "c1", status: .applied, path: request.path, linesAdded: 1, linesRemoved: 0, note: "Applied.")
    }

    func memory(_ command: AgentMemoryCommand) async throws -> String { "" }

    func inboxFolder() async -> String { "Inbox" }

    func dailyNote(for day: LocalDay) async throws -> DailyNoteTarget {
        DailyNoteTarget(path: "Daily/\(day).md", newNoteText: "# \(day)\n\n## Log\n")
    }
}

@MainActor
final class AssistantVaultCommandsTests: XCTestCase {
    // MARK: Commands

    func testCommandsParseWithArgumentsAndAliases() throws {
        let parsed = try XCTUnwrap(AssistantCommand.parse("  /Capture  buy milk\nand eggs "))
        XCTAssertEqual(parsed.command.name, "capture")
        XCTAssertEqual(parsed.arguments, "buy milk\nand eggs")
        XCTAssertEqual(AssistantCommand.parse("/brain-dump stuff")?.command.name, "dump")
        XCTAssertNil(AssistantCommand.parse("/nope hi"))
        XCTAssertNil(AssistantCommand.parse("capture milk"))
        XCTAssertEqual(AssistantCommand.expand("What is due?"), "What is due?")
        XCTAssertEqual(AssistantCommand.expand("/nope"), "/nope")
    }

    func testEveryCommandIsUniqueAndCarriesTheHouseRules() {
        let names = AssistantCommand.all.map(\.name)
        XCTAssertEqual(Set(names).count, names.count)
        let aliases = AssistantCommand.all.flatMap(\.aliases)
        XCTAssertTrue(Set(aliases).isDisjoint(with: names))
        XCTAssertEqual(Set(aliases).count, aliases.count)
        for command in AssistantCommand.all {
            XCTAssertEqual(command.name, command.name.lowercased())
            XCTAssertFalse(command.name.contains(" "))
            let prompt = command.prompt(arguments: "x")
            XCTAssertTrue(prompt.contains("Brody ran the command /\(command.name)"))
            XCTAssertTrue(prompt.contains("<arguments>\nx\n</arguments>"))
            XCTAssertTrue(prompt.contains("Never move, rename, delete"))
            if command.effect == .reads {
                XCTAssertFalse(command.playbook.contains("capture with"), "\(command.name) only reads")
            }
        }
        XCTAssertEqual(AssistantCommand.matching("re").map(\.name), ["resume", "recent", "resurface"])
        XCTAssertTrue(AssistantCommand.named("today")?.prompt(arguments: "").contains("(none)") == true)
    }

    func testACommandShowsAsTypedButSendsItsPlaybook() async throws {
        let transport = FakeAgentTransport([.success(agentResponse([.text("Plan saved.")], stop: "end_turn"))])
        let keys = FakeKeyStore()
        keys.key = "sk-ant-test"
        let session = AssistantSession(
            transport: transport, keyStore: keys, context: FakeAssistantContext(),
            configuration: AssistantTestClock.configuration, isEnabled: true)
        session.send("/today")
        await session.waitForCompletion()

        XCTAssertEqual(session.turns.first?.question, "/today")
        let opening = try XCTUnwrap(transport.requests.first?.messages.first?.content)
        let text = opening.map(utf8Text).joined()
        XCTAssertTrue(text.contains("Brody ran the command /today"))
        XCTAssertTrue(text.contains("get_daily_note"))
        let system = OrderedJSON.array(session.system).encoded()
        XCTAssertFalse(utf8Text(system).contains("Brody ran the command /today"), "the cached prefix never changes")
    }

    func testARoutineCanRunACommand() {
        let routine = AgentRoutine(name: "Morning", prompt: "/today", createdAt: AssistantTestClock.now)
        let question = RoutineScheduler.question(for: routine, at: AssistantTestClock.now, calendar: .current)
        XCTAssertTrue(question.contains("Scheduled routine \"Morning\""))
        XCTAssertTrue(question.contains("Brody ran the command /today"))
    }

    func testVaultReadToolsAreOfferedByDefaultAndWriteToolsOnlyWithAWorkspace() {
        let read = Set(AssistantTool.readOnly)
        XCTAssertTrue(read.isSuperset(of: [.getDailyNote, .listNotes, .getBacklinks, .resurfaceNotes]))
        XCTAssertTrue(Set(AssistantTool.vaultWrite).isSuperset(of: [.capture, .addUnderHeading]))
        XCTAssertTrue(read.isDisjoint(with: AssistantTool.vaultWrite))
        let capabilities = AgentCapabilities(AgentSettings())
        XCTAssertTrue(capabilities.tools.contains(.capture))
    }

    // MARK: Runner

    private func runner(
        _ workspace: AgentWorkspace? = CommandsWorkspace(), context: AssistantContext = FakeAssistantContext()
    )
        -> AssistantToolRunner
    {
        AssistantToolRunner(
            context: context, enabledTools: Set(AssistantTool.allCases), workspace: workspace,
            now: { AssistantTestClock.now }, timeZone: { AssistantTestClock.zone })
    }

    private func call(_ runner: AssistantToolRunner, _ name: String, _ input: String) async -> ToolRunResult {
        await runner.run(AgentToolUse(id: "t1", name: name, input: Data(input.utf8)))
    }

    func testCaptureGoesToTodaysInboxNoteWithTheAppsTime() async throws {
        let workspace = CommandsWorkspace()
        let result = await call(runner(workspace), "capture", #"{"text":"buy milk\n- [ ] call Sam","summary":"s"}"#)
        XCTAssertFalse(result.call.isError, result.call.errorMessage ?? "")
        XCTAssertEqual(
            workspace.requests,
            [
                .insert(
                    path: "Inbox/2026-11-12 captures.md", heading: nil,
                    text: "- 09:30 buy milk\n- [ ] 09:30 call Sam\n", newNoteText: "# Captures 2026-11-12\n\n")
            ])
        XCTAssertEqual(result.call.citations.first?.value, "Inbox/2026-11-12 captures.md")
    }

    func testCaptureToTheDailyNoteGoesUnderLog() async throws {
        let workspace = CommandsWorkspace()
        _ = await call(runner(workspace), "capture", #"{"text":"Shipped it","destination":"daily","summary":"s"}"#)
        XCTAssertEqual(
            workspace.requests,
            [
                .insert(
                    path: "Daily/2026-11-12.md", heading: "Log", text: "- 09:30 Shipped it\n",
                    newNoteText: "# 2026-11-12\n\n## Log\n")
            ])
    }

    func testAddUnderHeadingCreatesOnlyTodaysDailyNote() async throws {
        let workspace = CommandsWorkspace()
        _ = await call(
            runner(workspace), "add_under_heading",
            #"{"path":"/Daily/2026-11-12.md","heading":"Plan","text":"- 10:00 x","summary":"s"}"#)
        _ = await call(
            runner(workspace), "add_under_heading",
            #"{"path":"Daily/2026-11-11.md","heading":"Plan","text":"- 10:00 x","summary":"s"}"#)
        XCTAssertEqual(
            workspace.requests,
            [
                .insert(
                    path: "/Daily/2026-11-12.md", heading: "Plan", text: "- 10:00 x",
                    newNoteText: "# 2026-11-12\n\n## Log\n"),
                .insert(path: "Daily/2026-11-11.md", heading: "Plan", text: "- 10:00 x", newNoteText: nil),
            ])
    }

    func testAddUnderHeadingNeverCreatesANote() async throws {
        let workspace = CommandsWorkspace()
        _ = await call(
            runner(workspace), "add_under_heading", #"{"path":"a/b.md","heading":"Plan","text":"- x","summary":"s"}"#)
        XCTAssertEqual(workspace.requests, [.insert(path: "a/b.md", heading: "Plan", text: "- x", newNoteText: nil)])
        let empty = await call(
            runner(workspace), "add_under_heading", #"{"path":"a/b.md","heading":"Plan","text":"  ","summary":"s"}"#)
        XCTAssertTrue(empty.call.isError)
    }

    func testWriteCommandsAreRefusedWithoutAWorkspace() async {
        let result = await call(runner(nil), "capture", #"{"text":"x","summary":"s"}"#)
        XCTAssertTrue(result.call.isError)
    }

    // MARK: Vault reads

    private func context(_ root: URL, dailyPath: String = "Daily/2026-11-12.md") throws -> WorkspaceAssistantContext {
        let shell = AppModel(dependencies: .test())
        let directory = try makeTemporaryVault(self)
        return WorkspaceAssistantContext(
            vaultRoot: { root }, openLoops: shell.openLoops, projects: shell.projects, luunaWork: shell.luunaWork,
            calendarStore: FakeCalendarStore(),
            ledger: RestartLedger(url: directory.appendingPathComponent("restart-ledger.jsonl")),
            dailyNotePath: { day in "Daily/\(day).md" })
    }

    private func payload(_ result: ToolRunResult) throws -> [String: Any] {
        let block = try XCTUnwrap(parseJSONObject(result.block))
        let content = try XCTUnwrap(block["content"] as? String)
        return try XCTUnwrap(parseJSONObject(Data(content.utf8)), content)
    }

    func testDailyNoteIsFoundAtTheSettingsPathOrReportedMissing() async throws {
        let root = try makeTemporaryVault(self)
        try write("# Today\n## Log\n- 08:00 up\n", to: root.appendingPathComponent("Daily/2026-11-12.md"))
        let tools = runner(context: try context(root))
        let today = try payload(await call(tools, "get_daily_note", "{}"))
        XCTAssertEqual(today["path"] as? String, "Daily/2026-11-12.md")
        XCTAssertEqual(today["exists"] as? Bool, true)
        XCTAssertEqual(today["text"] as? String, "# Today\n## Log\n- 08:00 up\n")
        let missing = try payload(await call(tools, "get_daily_note", #"{"day":"2026-11-11"}"#))
        XCTAssertEqual(missing["exists"] as? Bool, false)
        XCTAssertNil(missing["text"])
    }

    func testAnUnreadableVaultMakesTheDailyNoteUnknownNotMissing() async throws {
        let root = try makeTemporaryVault(self).appendingPathComponent("gone", isDirectory: true)
        let result = await call(runner(context: try context(root)), "get_daily_note", "{}")
        XCTAssertTrue(result.call.isError, "a vault that can't be read never reports exists: false")
        let links = await call(runner(context: try context(root)), "get_backlinks", #"{"path":"a.md"}"#)
        XCTAssertTrue(links.call.isError, "a vault that can't be read never reports no backlinks")
    }

    func testListNotesShowsAgesAndKeepsExcludedFoldersOut() async throws {
        let root = try makeTemporaryVault(self)
        try write("one", to: root.appendingPathComponent("00-inbox/one.md"))
        try write("two", to: root.appendingPathComponent("00-inbox/sub/two.md"))
        try write("secret", to: root.appendingPathComponent("_private/x.md"))
        let tools = runner(context: try context(root))
        let listing = try payload(await call(tools, "list_notes", #"{"sort":"name"}"#))
        let paths = (listing["notes"] as? [[String: Any]])?.compactMap { $0["path"] as? String }
        XCTAssertEqual(paths, ["00-inbox/one.md", "00-inbox/sub/two.md"])
        XCTAssertEqual((listing["notes"] as? [[String: Any]])?.first?["age_days"] as? Int, 0)
        let inbox = try payload(await call(tools, "list_notes", #"{"folder":"00-inbox"}"#))
        XCTAssertEqual((inbox["folders"] as? [[String: Any]])?.first?["path"] as? String, "00-inbox/sub")
        let excluded = await call(tools, "list_notes", #"{"folder":"_private"}"#)
        XCTAssertTrue(excluded.call.isError)
        try write("private", to: root.appendingPathComponent("repo/private.md"))
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("repo/.git"), withIntermediateDirectories: true)
        let nested = await call(tools, "list_notes", #"{"folder":"repo"}"#)
        XCTAssertTrue(nested.call.isError, "a nested repository is never listed")
        let escape = await call(tools, "list_notes", #"{"folder":"../x"}"#)
        XCTAssertTrue(escape.call.isError)
    }

    func testBacklinksFindLinkingNotes() async throws {
        let root = try makeTemporaryVault(self)
        try write("# Alpha", to: root.appendingPathComponent("01-projects/alpha.md"))
        try write("See [[alpha]] today", to: root.appendingPathComponent("Daily/2026-11-12.md"))
        try write("Unrelated", to: root.appendingPathComponent("Daily/2026-11-11.md"))
        let tools = runner(context: try context(root))
        let links = try payload(await call(tools, "get_backlinks", #"{"path":"01-projects/alpha.md"}"#))
        let paths = (links["notes"] as? [[String: Any]])?.compactMap { $0["path"] as? String }
        XCTAssertEqual(paths, ["Daily/2026-11-12.md"])
        XCTAssertEqual(links["incomplete"] as? Bool, false)
    }

    // MARK: Writes through the review queue

    func testInsertsCreateAppendAndStayAdditions() throws {
        let root = try makeTemporaryVault(self)
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("00-inbox"), withIntermediateDirectories: true)
        try write("## Plan\n- one\n\n## Later\n- z\n", to: root.appendingPathComponent("01-projects/plan.md"))
        let app = try makeTemporaryVault(self)
        let store = VaultChangeStore(
            url: app.appendingPathComponent("changes.json"), journalURL: app.appendingPathComponent("journal.jsonl"))
        let changes = VaultChanges(
            store: store, vault: { NoteVault(root: root) }, editor: nil, settings: { AgentSettings() })
        let run = AgentRunContext(origin: "chat", conversationID: nil)
        let capture = VaultChangeRequest.insert(
            path: "00-inbox/captures.md", heading: nil, text: "- 09:30 a\n", newNoteText: "# Captures\n\n")

        XCTAssertEqual(try changes.propose(capture, summary: "", run: run).status, .applied)
        XCTAssertEqual(try changes.propose(capture, summary: "", run: run).status, .applied)
        XCTAssertEqual(
            try contents(of: root.appendingPathComponent("00-inbox/captures.md")),
            "# Captures\n\n- 09:30 a\n- 09:30 a\n")

        let plan = VaultChangeRequest.insert(
            path: "01-projects/plan.md", heading: "Plan", text: "- two", newNoteText: nil)
        let outcome = try changes.propose(plan, summary: "", run: run)
        XCTAssertEqual(outcome.status, .awaitingReview, "outside the auto-apply folders")
        XCTAssertEqual(outcome.linesRemoved, 0)
        XCTAssertEqual(changes.pending.first?.kind, .insert)
        XCTAssertEqual(changes.pending.first?.after, "## Plan\n- one\n- two\n\n## Later\n- z\n")

        let missing = VaultChangeRequest.insert(
            path: "00-inbox/captures.md", heading: "Wins", text: "- shipped", newNoteText: nil)
        XCTAssertEqual(try changes.propose(missing, summary: "", run: run).status, .applied)
        XCTAssertTrue(
            try contents(of: root.appendingPathComponent("00-inbox/captures.md")).hasSuffix(
                "- 09:30 a\n\n## Wins\n- shipped\n"))
        XCTAssertThrowsError(
            try changes.propose(
                .insert(path: "00-inbox/none.md", heading: "Plan", text: "x", newNoteText: nil), summary: "", run: run))
    }
}
