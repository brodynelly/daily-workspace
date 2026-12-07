import DailyCore
import XCTest

@testable import DailyWorkspace

/// The note tools never turn a read they could not finish into an empty result.
@MainActor
final class AssistantNoteReadTests: XCTestCase {
    private func context(_ root: URL) throws -> WorkspaceAssistantContext {
        let shell = AppModel(dependencies: .test())
        let directory = try makeTemporaryVault(self)
        return WorkspaceAssistantContext(
            vaultRoot: { root }, openLoops: shell.openLoops, projects: shell.projects, luunaWork: shell.luunaWork,
            calendarStore: FakeCalendarStore(),
            ledger: RestartLedger(url: directory.appendingPathComponent("restart-ledger.jsonl")))
    }

    private func search(_ context: AssistantContext, _ query: String) async -> ToolRunResult {
        let runner = AssistantToolRunner(
            context: context, enabledTools: Set(AssistantTool.readOnly), workspace: nil,
            now: { AssistantTestClock.now }, timeZone: { AssistantTestClock.zone })
        let input = #"{"query":"\#(query)","limit":8}"#
        return await runner.run(AgentToolUse(id: "t1", name: "search_notes", input: Data(input.utf8)))
    }

    private func payload(_ result: ToolRunResult) throws -> [String: Any] {
        let block = try XCTUnwrap(parseJSONObject(result.block))
        let content = try XCTUnwrap(block["content"] as? String)
        return try XCTUnwrap(parseJSONObject(Data(content.utf8)), content)
    }

    func testSearchSaysWhenPartOfTheVaultCouldNotBeRead() async throws {
        let root = try makeTemporaryVault(self)
        try write("Nothing to see here.", to: root.appendingPathComponent("01-projects/readable.md"))
        // "zebra é" in Latin-1 is not UTF-8, so the scan cannot read this note and its match is unknown.
        let latin1 = root.appendingPathComponent("02-areas/latin1.md")
        try FileManager.default.createDirectory(
            at: latin1.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data([0x7A, 0x65, 0x62, 0x72, 0x61, 0x20, 0xE9]).write(to: latin1)
        let vault = try context(root)

        let partial = await search(vault, "zebra")
        XCTAssertFalse(partial.call.isError, partial.call.errorMessage ?? "")
        let missed = try payload(partial)
        XCTAssertEqual((missed["hits"] as? [Any])?.count, 0)
        XCTAssertEqual(missed["incomplete"] as? Bool, true, "a match in an unreadable note is unknown, not absent")
        XCTAssertNotNil(missed["reason"] as? String)

        let found = try payload(await search(vault, "nothing"))
        XCTAssertEqual((found["hits"] as? [[String: Any]])?.first?["path"] as? String, "01-projects/readable.md")
        XCTAssertEqual(found["incomplete"] as? Bool, true, "hits from a partial scan say so too")

        let complete = try makeTemporaryVault(self)
        try write("Nothing to see here.", to: complete.appendingPathComponent("readable.md"))
        let whole = try payload(await search(try context(complete), "nothing"))
        XCTAssertNil(whole["incomplete"], "a complete scan reads as before")

        let gone = await search(try context(root.appendingPathComponent("gone")), "zebra")
        XCTAssertTrue(gone.call.isError, "a vault that can't be read never reports no matches")
    }

    func testTheSearchResultSaysIncompleteOnlyWhenItIs() async throws {
        let context = FakeAssistantContext()
        let whole = try payload(await search(context, "alpha"))
        XCTAssertEqual(Set(whole.keys), ["hits"], "a complete search is just its hits")
        context.searchIncomplete = true
        let partial = try payload(await search(context, "alpha"))
        XCTAssertEqual((partial["hits"] as? [[String: Any]])?.first?["path"] as? String, "01-projects/alpha/hub.md")
        XCTAssertEqual(partial["incomplete"] as? Bool, true)
        XCTAssertNotNil(partial["reason"] as? String)
    }

    func testAListableVaultWithOnlyAnOversizedNoteReturnsPartialSearchAndBacklinks() async throws {
        let root = try makeTemporaryVault(self)
        let path = "01-projects/large.md"
        try write(String(repeating: "x", count: 2_000_001), to: root.appendingPathComponent(path))
        let vault = try context(root)

        let search = try await vault.searchNotes(query: "x", limit: 8)
        XCTAssertTrue(search.hits.isEmpty)
        XCTAssertTrue(search.incomplete)
        let backlinks = try await vault.backlinks(path: path, limit: 8)
        XCTAssertTrue(backlinks.notes.isEmpty)
        XCTAssertTrue(backlinks.incomplete)
    }

    func testOversizedOmissionsReachAssistantPayloadsWithAndWithoutHits() async throws {
        for readable in [false, true] {
            let root = try makeTemporaryVault(self)
            try write(String(repeating: "x", count: 2_000_001), to: root.appendingPathComponent("large.md"))
            if readable {
                try write("A needle and [[large]].", to: root.appendingPathComponent("readable.md"))
            }
            let vault = try context(root)
            for query in ["needle", "absent"] {
                let result = await search(vault, query)
                XCTAssertFalse(result.call.isError, result.call.errorMessage ?? "")
                let body = try payload(result)
                XCTAssertEqual((body["hits"] as? [Any])?.count, readable && query == "needle" ? 1 : 0)
                XCTAssertEqual(body["incomplete"] as? Bool, true)
                XCTAssertNotNil(body["reason"] as? String)
            }
            let runner = AssistantToolRunner(
                context: vault, enabledTools: Set(AssistantTool.readOnly), workspace: nil,
                now: { AssistantTestClock.now }, timeZone: { AssistantTestClock.zone })
            for path in ["large.md", "absent.md"] {
                let input = #"{"path":"\#(path)","limit":8}"#
                let result = await runner.run(
                    AgentToolUse(id: "t1", name: "get_backlinks", input: Data(input.utf8)))
                XCTAssertFalse(result.call.isError, result.call.errorMessage ?? "")
                let body = try payload(result)
                XCTAssertEqual((body["notes"] as? [Any])?.count, readable && path == "large.md" ? 1 : 0)
                XCTAssertEqual(body["incomplete"] as? Bool, true)
            }
        }
    }

    func testWhollyUnreadableVaultRemainsUnknownNotEmpty() async throws {
        let root = try makeTemporaryVault(self)
        try Data([0xFF]).write(to: root.appendingPathComponent("unreadable.md"))
        let vault = try context(root)
        let result = await search(vault, "needle")
        XCTAssertTrue(result.call.isError)
        do {
            _ = try await vault.backlinks(path: "unreadable.md", limit: 8)
            XCTFail("An unreadable vault must not return empty backlinks")
        } catch let failure as ToolFailure {
            XCTAssertTrue(failure.message.contains("unknown, not empty"))
        }
    }

    func testAReadErrorIsNeverAnEmptyNote() throws {
        XCTAssertThrowsError(
            try WorkspaceAssistantContext.note("01-projects/a.md", maxBytes: 100) { _ in
                throw CocoaError(.fileReadUnknown)
            }
        ) { error in
            XCTAssertEqual(
                (error as? ToolFailure)?.message,
                "01-projects/a.md could not be read, so its text is unknown, not empty.")
        }

        // The end of the file is not an error: an empty note reads as empty.
        let empty = try WorkspaceAssistantContext.note("01-projects/a.md", maxBytes: 100) { _ in nil }
        XCTAssertEqual(empty.text, "")
        XCTAssertFalse(empty.truncated)

        let root = try makeTemporaryVault(self)
        try write("", to: root.appendingPathComponent("empty.md"))
        let file = VaultReadPolicy.Allowed(url: root.appendingPathComponent("empty.md"), path: "empty.md")
        XCTAssertEqual(try WorkspaceAssistantContext.read(file, maxBytes: 100).text, "")
    }
}
