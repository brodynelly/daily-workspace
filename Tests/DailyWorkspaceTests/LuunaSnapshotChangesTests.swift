import DailyCore
import XCTest

@testable import DailyWorkspace

/// "Snapshot to vault" through `VaultChanges`: always reviewed, the `luuna/` folder created only when a reviewed
/// change is applied, and only an earlier snapshot is ever replaced.
@MainActor
final class LuunaSnapshotChangesTests: XCTestCase {
    private var root: URL!
    private var settings = AgentSettings()
    private var store: VaultChangeStore!
    private let run = AgentRunContext(origin: VaultChanges.snapshotOrigin, conversationID: nil)
    private let path = "01-projects/app/luuna/board.md"
    private let header = LuunaSnapshotMarkdown.Header(
        id: "app", name: "App", origin: "http://127.0.0.1:7777", observedAt: Date(timeIntervalSince1970: 0))

    override func setUp() async throws {
        root = try makeTemporaryVault(self)
        try write("# App\n", to: root.appendingPathComponent("01-projects/app/app.md"))
        let app = try makeTemporaryVault(self)
        store = VaultChangeStore(
            url: app.appendingPathComponent("changes.json"), journalURL: app.appendingPathComponent("journal.jsonl"))
        settings = AgentSettings()
        settings.writeApproval = .autoApplyAll
    }

    private func makeChanges() -> VaultChanges {
        let root = root!
        return VaultChanges(
            store: store, vault: { NoteVault(root: root) }, editor: nil, settings: { [unowned self] in settings })
    }

    private var snapshot: String {
        LuunaSnapshotMarkdown.prompts([], project: header)
    }

    func testASnapshotWaitsForReviewAndCreatesItsFolderOnlyWhenApplied() throws {
        let changes = makeChanges()
        let folder = root.appendingPathComponent("01-projects/app/luuna")
        let outcome = try changes.propose(
            .snapshot(path: path, text: snapshot), summary: "", run: run, createsFolder: "luuna")
        XCTAssertEqual(outcome.status, .awaitingReview, "even when every other change applies at once")
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path), "nothing reaches the vault before review")

        let reloaded = makeChanges()
        let id = try XCTUnwrap(reloaded.pending.first?.id)
        XCTAssertEqual(reloaded.pending.first?.createsFolder, "luuna", "the folder rule survives a restart")
        try reloaded.apply(id)
        XCTAssertEqual(try contents(of: root.appendingPathComponent(path)), snapshot)
        XCTAssertFalse(try contents(of: store.journalURL).contains("generated"), "the journal holds hashes only")
    }

    func testOnlyTheNamedFolderInsideAnExistingProjectFolderMayBeCreated() {
        let changes = makeChanges()
        for (target, folder) in [
            ("01-projects/missing/luuna/board.md", "luuna"),
            ("01-projects/app/other/board.md", "luuna"),
            ("01-projects/app/luuna/deep/board.md", "luuna"),
            ("luuna/board.md", "luuna"),
            (path, "other"),
        ] {
            XCTAssertThrowsError(
                try changes.propose(
                    .snapshot(path: target, text: snapshot), summary: "", run: run, createsFolder: folder),
                target)
        }
        XCTAssertThrowsError(
            try changes.propose(.create(path: path, text: "x"), summary: "", run: run), "no folder without the rule")
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("01-projects/missing").path))
    }

    func testASnapshotReplacesOnlyAnEarlierSnapshot() throws {
        let changes = makeChanges()
        try write(snapshot, to: root.appendingPathComponent(path))
        let next = LuunaSnapshotMarkdown.prompts([], project: header).replacingOccurrences(of: "No prompts.", with: "-")
        let outcome = try changes.propose(
            .snapshot(path: path, text: next), summary: "", run: run, createsFolder: "luuna")
        XCTAssertEqual(outcome.status, .awaitingReview)
        XCTAssertEqual(changes.pending.first?.kind, .edit)
        XCTAssertEqual(changes.pending.first?.before, snapshot)

        try write("# Brody's own board\n", to: root.appendingPathComponent("01-projects/app/luuna/mine.md"))
        XCTAssertThrowsError(
            try changes.propose(
                .snapshot(path: "01-projects/app/luuna/mine.md", text: next), summary: "", run: run,
                createsFolder: "luuna"))
    }

    func testSnapshotsNeedVaultWrites() {
        settings.vaultWrites = false
        XCTAssertThrowsError(
            try makeChanges().propose(
                .snapshot(path: path, text: snapshot), summary: "", run: run, createsFolder: "luuna"))
    }
}
