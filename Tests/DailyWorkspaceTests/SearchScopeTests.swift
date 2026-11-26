import DailyCore
import XCTest

@testable import DailyWorkspace

/// Notes search and Backlinks read the vault under the exclusion policy (SYSTEM-INVENTORY §8.5): excluded paths are
/// never listed, matched or excerpted. The fixture vault holds a canary in every excluded class.
@MainActor
final class SearchScopeTests: XCTestCase {
    /// Every Markdown note in `Tests/Fixtures/vault` that the policy leaves in scope.
    private static let inScope = [
        "01-projects/atlas/atlas.md",
        "01-projects/atlas/notes/project-state.md",
        "01-projects/atlas/notes/restart.md",
        "01-projects/atlas/notes/run.md",
    ]

    func testSearchListsOnlyInScopeNotes() async throws {
        let root = try fixtureVault()
        let search = VaultSearchModel()
        await search.refresh(root: root)

        let all = search.results(for: "")
        XCTAssertEqual(all.map(\.path), Self.inScope)
        for note in all {
            XCTAssertFalse(note.text.contains("CANARY"), "\(note.path) carries an excluded canary")
        }
        XCTAssertEqual(search.index?.isComplete, true)
    }

    func testExcludedContentNeverMatchesOrExcerpts() async throws {
        let root = try fixtureVault()
        let search = VaultSearchModel()
        await search.refresh(root: root)

        for query in ["CANARY", "PRIVATE", "secret", "generated", "raw", "template", "old", "index-board", "nested"] {
            let results = search.results(for: query)
            XCTAssertTrue(
                results.allSatisfy { Self.inScope.contains($0.path) }, "\(query) matched an excluded note")
            for note in results {
                XCTAssertFalse(SearchExcerpt.make(text: note.text, query: query).contains("CANARY"))
            }
        }
        XCTAssertTrue(search.results(for: "CANARY").isEmpty)
    }

    func testANewVaultDropsTheOldIndex() async throws {
        let first = try fixtureVault()
        let second = try makeTemporaryVault(self)
        try write("# Only\n\nThe second vault.\n", to: second.appendingPathComponent("only.md"))
        let search = VaultSearchModel()
        await search.refresh(root: first)
        await search.refresh(root: second)
        XCTAssertEqual(search.results(for: "").map(\.path), ["only.md"])
        await search.refresh(root: nil)
        XCTAssertNil(search.index)
        XCTAssertTrue(search.results(for: "").isEmpty)
    }

    func testBacklinksSkipExcludedNotes() throws {
        let root = try fixtureVault()
        let target = "01-projects/atlas/atlas.md"
        try write("See [[atlas]].\n", to: root.appendingPathComponent("02-areas/reading.md"))
        for excluded in [
            "_private/link.md", "04-archive/link.md", "templates/link.md", "00-inbox/automation/link.md",
            "00-inbox/remarkable/link.md", "01-projects/atlas/links-board.md", "01-projects/nested/link.md",
            ".hidden/link.md",
        ] {
            try write("PRIVATE_LINK_CANARY [[atlas]]\n", to: root.appendingPathComponent(excluded))
        }

        let result = BacklinkResult.read(to: target, root: root, scope: .standard)
        XCTAssertEqual(result.links.map(\.path), ["02-areas/reading.md"])
        XCTAssertEqual(result.skippedUnreadable, 0)
    }

    // MARK: Excerpts

    func testExcerptSkipsFrontMatterAndHeadingsAndStripsMarks() {
        let text = "---\ntype: project\n---\n# Atlas\n\n## Plan\n- [ ] **Read** the `index` tests first.\n"
        XCTAssertEqual(SearchExcerpt.make(text: text, query: ""), "Read the index tests first.")
    }

    func testExcerptShowsTheLineThatMatches() {
        let text = "# Title\n\nFirst paragraph.\n\nThe word harbour is here.\n"
        XCTAssertEqual(SearchExcerpt.make(text: text, query: "HARBOUR"), "The word harbour is here.")
    }

    func testExcerptKeepsAMatchFarAlongALongLineInView() {
        let line = String(repeating: "lorem ipsum ", count: 20) + "needle at the end"
        let excerpt = SearchExcerpt.make(text: line, query: "needle")
        XCTAssertTrue(excerpt.hasPrefix("…"))
        XCTAssertTrue(excerpt.contains("needle at the end"))
        XCTAssertLessThanOrEqual(excerpt.count, SearchExcerpt.maxLength + 2)
    }

    func testIncompleteReadIsSaidNotHidden() {
        XCTAssertEqual(
            SearchResultsSection.incompleteText(1),
            "1 folder or note could not be read, so results may be missing notes.")
        XCTAssertEqual(
            SearchResultsSection.incompleteText(3),
            "3 folders or notes could not be read, so results may be missing notes.")
    }

    // MARK: Fixture

    /// A disposable copy of `Tests/Fixtures/vault`, with the nested repository's `.git` marker git cannot track.
    private func fixtureVault() throws -> URL {
        let parent = try makeTemporaryVault(self)
        let root = parent.appendingPathComponent("vault", isDirectory: true)
        try FileManager.default.copyItem(at: SnapshotVault.fixtureRoot, to: root)
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("01-projects/nested/.git"), withIntermediateDirectories: true)
        return root
    }
}
