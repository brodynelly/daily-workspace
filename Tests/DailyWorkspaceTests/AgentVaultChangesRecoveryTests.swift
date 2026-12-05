import DailyCore
import XCTest

@testable import DailyWorkspace

/// Changes that outlive a quit or a vault switch, and exact edits that must match bytes, not lookalike text.
@MainActor
final class AgentVaultChangesRecoveryTests: XCTestCase {
    private var root: URL!
    private var settings = AgentSettings()
    private var store: VaultChangeStore!
    private let chat = AgentRunContext(origin: "chat", conversationID: nil)

    override func setUp() async throws {
        root = try makeTemporaryVault(self)
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("00-inbox"), withIntermediateDirectories: true)
        try write("# Plan\n- one\n", to: root.appendingPathComponent("01-projects/plan.md"))
        let app = try makeTemporaryVault(self)
        store = VaultChangeStore(
            url: app.appendingPathComponent("changes.json"), journalURL: app.appendingPathComponent("journal.jsonl"))
        settings = AgentSettings()
    }

    private func makeChanges() -> VaultChanges {
        let root = root!
        return VaultChanges(
            store: store, vault: { NoteVault(root: root) }, editor: nil, settings: { [unowned self] in settings })
    }

    private var plan: URL { root.appendingPathComponent("01-projects/plan.md") }

    /// Finding 5: a quit after Apply wrote the note but before the queue was saved.
    func testAWriteInterruptedBeforeTheQueueWasSavedLoadsAsApplied() throws {
        let changes = makeChanges()
        _ = try changes.propose(.edit(path: "01-projects/plan.md", old: "- one", new: "- uno"), summary: "", run: chat)
        let id = try XCTUnwrap(changes.pending.first?.id)
        let queueBeforeApply = try Data(contentsOf: store.url)
        try changes.apply(id)
        try queueBeforeApply.write(to: store.url)

        let reopened = makeChanges()
        XCTAssertTrue(reopened.pending.isEmpty, "a change already in the note is not offered again")
        let applied = try XCTUnwrap(reopened.history.first { $0.id == id })
        XCTAssertEqual(applied.status, .applied)
        XCTAssertFalse(applied.autoApplied, "the journal says a person applied it")
        try reopened.undo(id)
        XCTAssertEqual(try contents(of: plan), "# Plan\n- one\n", "Undo still works")
        let journal = try contents(of: store.journalURL)
        XCTAssertEqual(journal.components(separatedBy: #""event":"applied""#).count - 1, 1, "not journaled twice")
        XCTAssertFalse(journal.contains("uno"), "the journal holds hashes, never note text")
    }

    /// Finding 5: the note on disk decides each waiting change; one that matches neither side is only flagged.
    func testOnLoadEachWaitingChangeFollowsItsNote() throws {
        settings.writeApproval = .review
        let changes = makeChanges()
        _ = try changes.propose(.create(path: "00-inbox/written.md", text: "Written"), summary: "", run: chat)
        _ = try changes.propose(.create(path: "00-inbox/waiting.md", text: "Waiting"), summary: "", run: chat)
        _ = try changes.propose(.append(path: "01-projects/plan.md", text: "- two"), summary: "", run: chat)
        // Written before a quit that left neither the journal line nor the queue status.
        try write("Written\n", to: root.appendingPathComponent("00-inbox/written.md"))
        try write("# Plan\n- edited in Obsidian\n", to: plan)

        let reopened = makeChanges()
        XCTAssertEqual(reopened.history.first { $0.path == "00-inbox/written.md" }?.status, .applied)
        XCTAssertEqual(reopened.pending.map(\.path).sorted(), ["00-inbox/waiting.md", "01-projects/plan.md"])
        let edited = try XCTUnwrap(reopened.pending.first { $0.path == "01-projects/plan.md" })
        let waiting = try XCTUnwrap(reopened.pending.first { $0.path == "00-inbox/waiting.md" })
        XCTAssertEqual(Array(reopened.needsRecovery.keys), [edited.id], "only the edited note needs a person")
        XCTAssertNil(reopened.needsRecovery[waiting.id])
        XCTAssertEqual(try contents(of: plan), "# Plan\n- edited in Obsidian\n", "nothing is resolved by itself")
        reopened.reject(edited.id)
        XCTAssertTrue(reopened.needsRecovery.isEmpty)
        let journal = try contents(of: store.journalURL)
        XCTAssertEqual(journal.components(separatedBy: #""actor":"recovery""#).count - 1, 1)
        XCTAssertFalse(journal.contains("Written"))
    }

    /// The app loads the queue before the vault resolves: reconcile does nothing without a vault, settles the
    /// change once the vault is set, and a second call changes nothing.
    func testReconcileWaitsForAVaultAndRunsOnce() throws {
        settings.writeApproval = .review
        _ = try makeChanges().propose(.create(path: "00-inbox/written.md", text: "Written"), summary: "", run: chat)
        try write("Written\n", to: root.appendingPathComponent("00-inbox/written.md"))
        var selected: URL?
        let changes = VaultChanges(
            store: store, vault: { selected.map { NoteVault(root: $0) } }, editor: nil,
            settings: { [unowned self] in settings })
        changes.reconcile()
        XCTAssertEqual(changes.pending.map(\.path), ["00-inbox/written.md"], "no vault yet: nothing is decided")

        selected = root
        changes.reconcile()
        changes.reconcile()
        XCTAssertTrue(changes.pending.isEmpty)
        XCTAssertEqual(changes.history.first?.status, .applied)
        let journal = try contents(of: store.journalURL)
        XCTAssertEqual(journal.components(separatedBy: #""actor":"recovery""#).count - 1, 1, "journaled once")
    }

    /// A merge that undid itself (`after` equal to `before`) was never approved, so a reload keeps it waiting.
    func testAChangeThatUndidItselfKeepsWaitingOnLoad() throws {
        let changes = makeChanges()
        _ = try changes.propose(.append(path: "01-projects/plan.md", text: "- two"), summary: "", run: chat)
        _ = try changes.propose(.edit(path: "01-projects/plan.md", old: "- two\n", new: ""), summary: "", run: chat)
        let id = try XCTUnwrap(changes.pending.first?.id)
        XCTAssertEqual(changes.pending.first.map { Data($0.after.utf8) }, Data("# Plan\n- one\n".utf8))

        let reopened = makeChanges()
        XCTAssertEqual(reopened.pending.map(\.id), [id])
        XCTAssertFalse(try contents(of: store.journalURL).contains(#""event":"applied""#))
    }

    /// Apply on a note that already holds the change records the person who applied it, not `recovery`.
    func testApplyingANoteThatAlreadyHoldsTheChangeIsJournaledAsTheUser() throws {
        let changes = makeChanges()
        _ = try changes.propose(.edit(path: "01-projects/plan.md", old: "- one", new: "- uno"), summary: "", run: chat)
        let id = try XCTUnwrap(changes.pending.first?.id)
        try write("# Plan\n- uno\n", to: plan)

        try changes.apply(id)
        XCTAssertEqual(changes.history.first?.status, .applied)
        XCTAssertEqual(changes.history.first?.autoApplied, false)
        let journal = try contents(of: store.journalURL)
        XCTAssertTrue(journal.contains(#""actor":"user""#))
        XCTAssertFalse(journal.contains(#""actor":"recovery""#))
    }

    /// After a switch, another vault's change is no longer flagged; it is checked again once its vault is back.
    func testAnotherVaultsChangeIsNotFlaggedAfterASwitch() throws {
        let other = try makeTemporaryVault(self)
        var selected: URL? = root
        let changes = VaultChanges(
            store: store, vault: { selected.map { NoteVault(root: $0) } }, editor: nil,
            settings: { [unowned self] in settings })
        _ = try changes.propose(.append(path: "01-projects/plan.md", text: "- two"), summary: "", run: chat)
        try write("# Plan\n- edited in Obsidian\n", to: plan)
        changes.reconcile()
        XCTAssertEqual(changes.needsRecovery.count, 1)

        selected = other
        changes.reconcile()
        XCTAssertTrue(changes.needsRecovery.isEmpty)
        selected = root
        changes.reconcile()
        XCTAssertEqual(changes.needsRecovery.count, 1)
        XCTAssertEqual(changes.pending.count, 1, "never resolved by itself")
    }

    /// Finding 11: applying in the wrong vault, or with none, leaves the change waiting for its own.
    func testAChangeWaitsForItsVaultAndAppliesAfterSwitchingBack() throws {
        let other = try makeTemporaryVault(self)
        try FileManager.default.createDirectory(
            at: other.appendingPathComponent("01-projects"), withIntermediateDirectories: true)
        var selected: URL? = root
        let changes = VaultChanges(
            store: store, vault: { selected.map { NoteVault(root: $0) } }, editor: nil,
            settings: { [unowned self] in settings })
        _ = try changes.propose(.append(path: "01-projects/plan.md", text: "- two"), summary: "", run: chat)
        let id = try XCTUnwrap(changes.pending.first?.id)

        selected = other
        XCTAssertThrowsError(try changes.apply(id)) { error in
            XCTAssertTrue(VaultChanges.describe(error).contains(root.lastPathComponent), "names the vault to select")
        }
        selected = nil
        XCTAssertThrowsError(try changes.apply(id))
        XCTAssertEqual(changes.pending.map(\.id), [id], "still waiting")

        selected = root
        try changes.apply(id)
        XCTAssertEqual(try contents(of: plan), "# Plan\n- one\n- two\n")
        XCTAssertEqual(changes.history.first?.status, .applied)
    }

    /// Finding 15: a precomposed é must not match an e followed by a combining accent.
    func testAnExactEditMatchesBytesNotLookalikeText() throws {
        let note = root.appendingPathComponent("01-projects/cafe.md")
        let stored = "Order: cafe\u{301} au lait\n"
        try write(stored, to: note)
        let changes = makeChanges()
        XCTAssertThrowsError(
            try changes.propose(
                .edit(path: "01-projects/cafe.md", old: "caf\u{e9} au lait", new: "tea"), summary: "", run: chat)
        ) { error in
            XCTAssertTrue(VaultChanges.describe(error).contains("was not found"))
        }
        XCTAssertTrue(changes.changes.isEmpty)
        XCTAssertEqual(try Data(contentsOf: note), Data(stored.utf8))
        XCTAssertThrowsError(
            try VaultChanges.replacing("cafe", with: "tea", in: stored, path: "cafe.md"),
            "a match never splits a character")

        let replaced = try VaultChanges.replacing("cafe\u{301}", with: "tea", in: stored, path: "cafe.md")
        XCTAssertEqual(Data(replaced.utf8), Data("Order: tea au lait\n".utf8))
    }
}
