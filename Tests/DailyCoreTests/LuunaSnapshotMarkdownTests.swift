import XCTest

@testable import DailyCore

final class LuunaSnapshotMarkdownTests: XCTestCase {
    private let header = LuunaSnapshotMarkdown.Header(
        id: "daily-workspace", name: "Daily Workspace", origin: "http://127.0.0.1:7777",
        observedAt: Date(timeIntervalSince1970: 1_764_892_800))

    private static let board = """
        {"columns":[
          {"column":{"id":"backlog","title":"Backlog"},"cards":[
            {"column":"backlog","kind":"ticket","project_id":"daily-workspace","title":"Fix [ ] parsing\\nnow",
             "ticket_id":"t-1"},
            {"column":"backlog","kind":"ticket","project_id":"other","title":"Someone else's","ticket_id":"t-9"}]},
          {"column":{"id":"plan","title":"Plan"},"cards":[
            {"column":"plan","kind":"workflow","project_id":"daily-workspace","title":"Plan it",
             "ticket_id":"t-2","run_id":"r-7","state":"in_progress"}]},
          {"column":{"id":"done","title":"Done"},"cards":[]}],
         "note":"Read-only."}
        """

    func testPathsGoInTheHubsOwnFolderUnderProjects() {
        XCTAssertEqual(
            LuunaSnapshotMarkdown.path(for: .roots, hubPath: "01-projects/daily-workspace/daily-workspace.md"),
            "01-projects/daily-workspace/luuna/roots.md")
        XCTAssertEqual(
            LuunaSnapshotMarkdown.path(for: .board, hubPath: "01-projects/area/app/app.md"),
            "01-projects/area/app/luuna/board.md")
        XCTAssertNil(LuunaSnapshotMarkdown.path(for: .board, hubPath: "01-projects/loose.md"))
        XCTAssertNil(LuunaSnapshotMarkdown.path(for: .board, hubPath: "02-areas/app/app.md"))
        XCTAssertNil(LuunaSnapshotMarkdown.path(for: .board, hubPath: "01-projects/../x/x.md"))
    }

    func testTheBoardIsMarkedGeneratedWithStatusesVerbatimAndNoCheckboxes() throws {
        let board = try JSONDecoder().decode(LuunaBoard.self, from: Data(Self.board.utf8))
        let text = LuunaSnapshotMarkdown.board(board, project: header)
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        XCTAssertEqual(
            Array(lines.prefix(8)),
            [
                "---", "generated: daily-workspace", "source: luuna", "project: \"daily-workspace\"",
                "origin: \"http://127.0.0.1:7777\"", "view: board", "observed: 2025-12-05T00:00:00Z", "---",
            ])
        XCTAssertTrue(LuunaSnapshotMarkdown.isSnapshot(text))
        XCTAssertTrue(lines.contains("- Fix \\[ \\] parsing now · kind: ticket · ticket t-1"))
        XCTAssertTrue(lines.contains("- Plan it · kind: workflow · ticket t-2 · run r-7 · state: in_progress"))
        XCTAssertFalse(text.contains("Someone else's"), "only the project's own cards")
        XCTAssertTrue(lines.contains("## Done"))
        XCTAssertTrue(lines.contains("No cards."))
        XCTAssertFalse(text.contains("- [ ]") || text.contains("- [x]"), "a snapshot never has checkboxes")
        XCTAssertTrue(text.hasSuffix("\n"))
    }

    func testKnowledgeViewsKeepNativeWordsAndSayWhatWasNotRead() throws {
        let memory = try KnowledgeFixtures.decode([LuunaMemoryRecord].self, KnowledgeFixtures.memory)
        let expertise = LuunaSnapshotMarkdown.expertise(memory, project: header)
        XCTAssertTrue(expertise.contains("· scope: process ·"))
        XCTAssertTrue(expertise.contains("id mem-4"))

        let prompts = try KnowledgeFixtures.decode([LuunaPromptRecord].self, KnowledgeFixtures.prompts)
        XCTAssertTrue(
            LuunaSnapshotMarkdown.prompts(prompts, project: header).contains("- implement · version 2\n"))

        let intent = try KnowledgeFixtures.decode(LuunaIntentView.self, KnowledgeFixtures.intent)
        let proposals = try KnowledgeFixtures.decode([LuunaIntentProposal].self, KnowledgeFixtures.proposals)
        let roots = LuunaSnapshotMarkdown.roots(intent, proposals: proposals, project: header)
        XCTAssertTrue(roots.contains("- kanban-board · kind: idea · status: growing · by agent"))
        XCTAssertTrue(roots.contains("- one-window → serves → own-the-day"))
        XCTAssertTrue(roots.contains("- kanban-board → supports → n-missing"), "an unknown node keeps its id")
        XCTAssertTrue(roots.contains("kind: link · status: pending · n-idea → serves → n-why"))
        XCTAssertTrue(
            LuunaSnapshotMarkdown.roots(intent, proposals: nil, project: header)
                .contains("Proposals were not read, so they are not listed."))
    }

    func testOnlyAGeneratedNoteCountsAsASnapshot() {
        XCTAssertFalse(LuunaSnapshotMarkdown.isSnapshot("# Board\n- generated: daily-workspace\n"))
        XCTAssertFalse(LuunaSnapshotMarkdown.isSnapshot("---\ntitle: x\n---\ngenerated: daily-workspace\n"))
        XCTAssertTrue(LuunaSnapshotMarkdown.isSnapshot("---\r\ngenerated: daily-workspace\r\n---\r\n"))
    }

    func testRuntimeTextCannotBecomeMarkdownStructure() {
        XCTAssertEqual(
            LuunaSnapshotMarkdown.inline("[[note]] `x` <b> #tag\n\n**bold**"),
            "\\[\\[note\\]\\] \\`x\\` \\<b\\> \\#tag \\*\\*bold\\*\\*")
        XCTAssertEqual(LuunaSnapshotMarkdown.quoted("a\"b"), "\"a\\\"b\"")
    }
}
