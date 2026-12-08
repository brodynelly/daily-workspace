import DailyCore
import XCTest

@testable import DailyWorkspace

/// Notes search and Backlinks read the vault under the exclusion policy (`VaultScope`): excluded paths are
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
        XCTAssertFalse(search.isScanning)
        XCTAssertTrue(search.results(for: "").isEmpty)
    }

    func testMissingOrUnauthorizedVaultReportsItsState() {
        XCTAssertEqual(
            SearchResultsSection.vaultStatus(.notConfigured)?.text,
            "Choose your Obsidian vault folder to use notes.")
        XCTAssertEqual(
            SearchResultsSection.vaultStatus(.needsReauthorization)?.text,
            "Choose the vault folder again to restore access.")
        XCTAssertEqual(SearchResultsSection.vaultStatus(.unavailable("Folder moved"))?.text, "Folder moved")
        XCTAssertNil(SearchResultsSection.vaultStatus(.available(URL(fileURLWithPath: "/vault"))))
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

    // MARK: Browse scope (Notes list, search and Backlinks only)

    func testBrowseSearchListsExcludedClassesButNeverHiddenOrNestedRepositories() async throws {
        let root = try fixtureVault()
        try write("DOTFOLDER_MARKER\n", to: root.appendingPathComponent(".hidden/note.md"))
        let search = VaultSearchModel(scope: .browse)
        await search.refresh(root: root)

        let paths = search.results(for: "").map(\.path)
        XCTAssertEqual(
            paths,
            [
                "_private/secret.md", "00-inbox/automation/generated.md", "00-inbox/remarkable/raw.md",
                "01-projects/atlas/atlas.md", "01-projects/atlas/index-board.md",
                "01-projects/atlas/notes/project-state.md", "01-projects/atlas/notes/restart.md",
                "01-projects/atlas/notes/run.md", "04-archive/old.md", "templates/template.md",
            ])
        XCTAssertFalse(paths.contains { $0.hasPrefix("01-projects/nested/") }, "A nested repository stays out")
        XCTAssertTrue(search.results(for: "DOTFOLDER_MARKER").isEmpty, "Hidden paths stay out")
    }

    func testBrowseBacklinksIncludeArchiveAndTemplatesButNotHiddenOrNested() throws {
        let root = try fixtureVault()
        let target = "01-projects/atlas/atlas.md"
        for linking in ["04-archive/link.md", "_private/link.md", "templates/link.md", ".hidden/link.md"] {
            try write("[[atlas]]\n", to: root.appendingPathComponent(linking))
        }
        try write("[[atlas]]\n", to: root.appendingPathComponent("01-projects/nested/link.md"))
        let result = BacklinkResult.read(to: target, root: root, scope: .browse)
        XCTAssertEqual(result.links.map(\.path), ["_private/link.md", "04-archive/link.md", "templates/link.md"])
    }

    func testOnlyNotesBrowsesTheWiderScope() {
        XCTAssertEqual(VaultScope.standard.exclusion(forPath: "04-archive/old.md", isDirectory: false), .archive)
        XCTAssertNil(VaultScope.browse.exclusion(forPath: "04-archive/old.md", isDirectory: false))
        XCTAssertNil(VaultScope.browse.exclusion(forPath: "_private/secret.md", isDirectory: false))
        XCTAssertEqual(VaultScope.browse.exclusion(forPath: ".obsidian/app.md", isDirectory: false), .hidden)
        XCTAssertEqual(
            VaultScope.browse.exclusion(forPath: "00-inbox/.ingest/x.md", isDirectory: false), .hidden)
        XCTAssertEqual(VaultSearchModel().scopeForTests, .standard, "Search defaults to the standard scope")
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

    func testExcerptHandlesBOMCRLFAndAnExactFrontMatterDelimiter() {
        let note = "\u{FEFF}---\r\nfield: metadata\r\n---not a delimiter\r\n...\r\n# Heading\r\nFirst body line.\r\n"
        XCTAssertEqual(SearchExcerpt.make(text: note, query: "metadata"), "First body line.")
        XCTAssertEqual(SearchExcerpt.body(of: "---\n---\nBody text."), "Body text.")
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
            "1 folder or note was skipped, so results may be missing notes.")
        XCTAssertEqual(
            SearchResultsSection.incompleteText(3),
            "3 folders or notes were skipped, so results may be missing notes.")
    }

    /// Exercise the actual browse-scope readers and the status used by Search, not just warning copy.
    /// Invalid UTF-8 is a deterministic read failure even when tests run with elevated file permissions.
    func testPartialBrowseScansWarnWithAndWithoutHits() async throws {
        for oversized in [false, true] {
            for unreadable in [false, true] where oversized || unreadable {
                for readable in [false, true] {
                    let root = try makeTemporaryVault(self)
                    if oversized {
                        try write(
                            String(repeating: "x", count: 2_000_001),
                            to: root.appendingPathComponent("large.md"))
                    }
                    if unreadable {
                        try Data([0xFF]).write(to: root.appendingPathComponent("unreadable.md"))
                    }
                    if readable {
                        try write("A needle and [[target]].", to: root.appendingPathComponent("readable.md"))
                    }
                    let skipped = (oversized ? 1 : 0) + (unreadable ? 1 : 0)
                    let search = VaultSearchModel(scope: .browse)
                    await search.refresh(root: root)
                    let index = try XCTUnwrap(search.index)
                    XCTAssertFalse(index.isComplete)
                    XCTAssertEqual(index.skippedCount, skipped)
                    XCTAssertEqual(index.skippedUnreadable, unreadable ? 1 : 0)
                    XCTAssertEqual(index.oversizedNotes.count, oversized ? 1 : 0)

                    for query in ["", "needle", "absent"] {
                        let results = search.results(for: query)
                        XCTAssertEqual(results.count, readable && query != "absent" ? 1 : 0)
                        let status = try XCTUnwrap(
                            SearchResultsSection.status(
                                notes: index.notes.count, results: results.count, query: query,
                                skipped: index.skippedCount))
                        XCTAssertEqual(status.tone, .attention)
                        XCTAssertTrue(status.text.contains("skipped"))
                        XCTAssertFalse(status.text.contains("The vault has no Markdown notes"))
                        XCTAssertFalse(status.text.contains("No notes match"))
                    }

                    for target in ["target.md", "absent.md"] {
                        let backlinks = BacklinkResult.read(to: target, root: root, scope: .browse)
                        XCTAssertEqual(backlinks.links.count, readable && target == "target.md" ? 1 : 0)
                        XCTAssertEqual(backlinks.skippedCount, skipped)
                        XCTAssertEqual(backlinks.skippedUnreadable, unreadable ? 1 : 0)
                        XCTAssertTrue(backlinks.incompleteText.contains("may be missing"))
                    }
                }
            }
        }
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
