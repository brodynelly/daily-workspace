import DailyCore
import Foundation

extension ToolFailure: LocalizedError {
    var errorDescription: String? { message }
}

/// The Assistant's vault changes: computed against the note on disk, applied at once or queued for review per
/// Settings → AI → Agent, saved with their before and after text (`vault-changes.json`), audited by hash
/// (`vault-journal.jsonl`) and undoable while the note still holds what the Assistant wrote.
///
/// Every write keeps the vault invariants: an exact, visible, in-scope Markdown path in an existing folder (never
/// the vault root), atomic saves that refuse a note changed since it was read, no deletes, renames or moves, and
/// the open editor's unsaved edits are never overwritten.
@MainActor
final class VaultChanges: ObservableObject {
    @Published private(set) var changes: [VaultChange] = []
    /// Set when the queue or journal could not be read or saved.
    @Published private(set) var storageError: String?
    /// Waiting changes whose note now holds neither the text they were computed against nor the text they write,
    /// with why. A person decides what happens to each; worked out by `reconcile()`, never saved.
    @Published private(set) var needsRecovery: [UUID: String] = [:]

    /// Called after a change reaches disk (applied or undone), e.g. to refresh the note index.
    var onWrite: (() -> Void)?

    private let store: VaultChangeStore
    private var needsHistoryReload = false
    private let vault: () -> NoteVault?
    private weak var editor: (any OpenNoteEditing)?
    private let settings: () -> AgentSettings
    private let scope: VaultScope
    private let now: () -> Date
    /// Changes applied without review per run, against `maxAutoWritesPerRun`.
    private(set) var autoApplied: [UUID: Int] = [:]

    init(
        store: VaultChangeStore, vault: @escaping () -> NoteVault?, editor: (any OpenNoteEditing)?,
        settings: @escaping () -> AgentSettings, scope: VaultScope = .standard, now: @escaping () -> Date = { Date() }
    ) {
        self.store = store
        self.vault = vault
        self.editor = editor
        self.settings = settings
        self.scope = scope
        self.now = now
        loadHistory()
    }

    private func loadHistory() {
        do {
            changes = try store.load()
            needsHistoryReload = false
            storageError = nil
            reconcile()
        } catch {
            needsHistoryReload = true
            Log.assistant.error("The vault change queue could not be read: \(Log.code(error), privacy: .public)")
            storageError = "The Assistant's change history could not be read."
        }
    }

    /// Changes waiting for review, oldest first.
    var pending: [VaultChange] { changes.filter { $0.status == .pending }.sorted { $0.createdAt < $1.createdAt } }
    /// Finished changes, newest first.
    var history: [VaultChange] { changes.filter { $0.status != .pending }.sorted { $0.updatedAt > $1.updatedAt } }

    // MARK: Proposals

    /// Compute `request` against the note and apply or queue it. A second change to a note that already has one
    /// waiting is folded into it, so review always shows one before/after per note.
    /// `createsFolder` names the one missing folder (the note's own) that applying it may create; only Luuna
    /// snapshots pass it, and their run origin (`snapshotOrigin`) always waits for review.
    func propose(
        _ request: VaultChangeRequest, summary: String, run: AgentRunContext, createsFolder: String? = nil
    ) throws -> VaultChangeOutcome {
        let limits = settings()
        guard limits.vaultWrites else { throw ToolFailure("Vault writes are off in Settings → AI → Agent.") }
        if needsHistoryReload {
            loadHistory()
            guard !needsHistoryReload else {
                throw ToolFailure("The change history must be readable before proposing a change.")
            }
        }
        let (vault, allowed) = try target(request.path, createsFolder: createsFolder)
        if let editor, editor.relativePath == allowed.path, editor.hasUnsavedEdits {
            throw ToolFailure("\(allowed.path) is open in Notes with unsaved edits. Try again after Brody saves it.")
        }
        let onDisk = try vault.exists(allowed.url) ? load(vault, allowed.url) : nil
        let queued = waiting(at: allowed.path, in: vault, onDisk: onDisk)
        let base = queued?.after ?? onDisk
        let (kind, after) = try Self.compute(request, base: base, path: allowed.path)
        guard after.utf8.count <= limits.maxNoteBytes else {
            throw ToolFailure("The note would exceed \(limits.maxNoteBytes) bytes. Split it into smaller notes.")
        }
        guard !Self.sameBytes(after, base) else {
            throw ToolFailure("That change leaves \(allowed.path) exactly as it is.")
        }
        let change: VaultChange
        let event: VaultJournalEntry.Event
        if var merged = queued {
            merged.kind = Self.mergedKind(merged.kind, kind)
            merged.after = after
            merged.summary = [merged.summary, summary].filter { !$0.isEmpty }.joined(separator: " ")
            merged.updatedAt = now()
            change = merged
            event = .updated
        } else {
            var created = VaultChange(
                kind: kind, path: allowed.path, before: onDisk, after: after, summary: summary, origin: run.origin,
                conversationID: run.conversationID, vault: Self.identity(of: vault), createdAt: now())
            created.createsFolder = createsFolder
            change = created
            event = .proposed
        }
        // The audit event and the before/after text must be on disk before anything can reach the vault.
        try recordDurably(change, event)
        let diff = LineDiff(before: change.before ?? "", after: change.after)
        // A change already waiting keeps waiting: whatever made it need review still holds after a merge.
        let reason =
            queued == nil
            ? reviewReason(change, diff: diff, run: run, limits: limits)
            : "it joins a change already waiting"
        if let reason {
            return VaultChangeOutcome(
                changeID: change.id.uuidString, status: .awaitingReview, path: change.path,
                linesAdded: diff.added, linesRemoved: diff.removed,
                note: "Queued for Brody's review (\(reason)). It is not in the vault yet; say so.")
        }
        do {
            try apply(change.id, actor: "policy")
        } catch {
            throw ToolFailure("\(change.path) could not be changed: \(Self.describe(error))")
        }
        autoApplied[run.id, default: 0] += 1
        return VaultChangeOutcome(
            changeID: change.id.uuidString, status: .applied, path: change.path, linesAdded: diff.added,
            linesRemoved: diff.removed, note: "Applied. Brody can review or undo it in the Assistant's Changes list.")
    }

    // MARK: Review actions

    /// Write a pending change. Refused, and marked failed, when the note no longer matches what it was computed
    /// against. Refused and left waiting while its vault is not the selected, reachable one. `actor` is `user` for
    /// a review click and `policy` for an automatic apply.
    func apply(_ id: UUID, actor: String = "user") throws {
        guard var change = changes.first(where: { $0.id == id }), change.status == .pending else {
            throw VaultError.io("This change is no longer waiting for review.")
        }
        // Another vault being selected says nothing about the change, so it keeps waiting for its own.
        let selected = try selectedVault(for: change)
        if settle(change, in: selected, actor: actor) { return }
        do {
            let (vault, allowed) = try target(change.path, for: change)
            try write(
                change.after, replacing: change.before, at: allowed, in: vault, createsFolder: change.createsFolder)
        } catch {
            fail(id, reason: Self.describe(error))
            throw error
        }
        change.status = .applied
        change.autoApplied = actor == "policy"
        change.appliedAt = now()
        change.updatedAt = now()
        change.failure = nil
        upsert(change)
        record(change, .applied, actor: actor)
        persist()
        onWrite?()
    }

    func reject(_ id: UUID) {
        guard var change = changes.first(where: { $0.id == id }), change.status == .pending else { return }
        change.status = .rejected
        change.updatedAt = now()
        upsert(change)
        record(change, .rejected, actor: "user")
        persist()
    }

    /// Put the note back as it was before an applied change, only if it still holds exactly what was written.
    func undo(_ id: UUID) throws {
        guard var change = changes.first(where: { $0.id == id }), change.canUndo, let before = change.before else {
            throw VaultError.io("Only an applied change to an existing note can be undone.")
        }
        let (vault, allowed) = try target(change.path, for: change)
        if settleUndo(change, in: vault, actor: "user") { return }
        do {
            try write(before, replacing: change.after, at: allowed, in: vault)
        } catch VaultError.conflict {
            throw VaultError.io("\(change.path) changed after the Assistant wrote it, so it was left as it is.")
        }
        change.status = .undone
        change.updatedAt = now()
        upsert(change)
        record(change, .undone, actor: "user")
        persist()
        onWrite?()
    }

    // MARK: Writing

    private func load(_ vault: NoteVault, _ url: URL) throws -> String {
        do {
            return try vault.load(url).text
        } catch VaultError.notUTF8 {
            throw ToolFailure("That note is not UTF-8 text, so it is left untouched.")
        }
    }

    /// Replace the note's text, or create it when `expected` is nil, through the editor when it is open there.
    private func write(
        _ text: String, replacing expected: String?, at allowed: VaultReadPolicy.Allowed, in vault: NoteVault,
        createsFolder: String? = nil
    ) throws {
        guard let expected else {
            guard !vault.exists(allowed.url) else { throw VaultError.alreadyExists }
            let parent = allowed.url.deletingLastPathComponent()
            if let createsFolder, parent.lastPathComponent == createsFolder, !Self.isFolder(parent) {
                // The one folder a reviewed snapshot may add; its own parent must already exist.
                try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: false)
            }
            _ = try vault.create(allowed.url, initialText: text, requireExistingParent: true)
            return
        }
        guard vault.exists(allowed.url) else { throw VaultError.missing }
        let loaded = try vault.load(allowed.url)
        guard Self.sameBytes(loaded.text, expected) else { throw VaultError.conflict }
        if let editor, editor.relativePath == allowed.path {
            guard !editor.hasUnsavedEdits, Self.sameBytes(editor.text, expected) else { throw VaultError.conflict }
            try editor.applyReviewed(text, expecting: loaded.snapshot)
        } else {
            _ = try vault.save(text, to: allowed.url, expecting: loaded.snapshot)
        }
    }

    // MARK: Bookkeeping

    private func upsert(_ change: VaultChange) {
        if change.status != .pending { needsRecovery[change.id] = nil }
        if let index = changes.firstIndex(where: { $0.id == change.id }) {
            changes[index] = change
        } else {
            changes.append(change)
        }
    }

    private func fail(_ id: UUID, reason: String) {
        guard var change = changes.first(where: { $0.id == id }) else { return }
        change.status = .failed
        change.failure = reason
        change.updatedAt = now()
        upsert(change)
        record(change, .failed, actor: "policy")
        persist()
    }

    /// Journal `event` and save the queue with `change`, or change nothing and throw: used before a write, so a
    /// change never reaches the vault without its audit line and its before/after text.
    private func recordDurably(_ change: VaultChange, _ event: VaultJournalEntry.Event) throws {
        let previous = changes
        upsert(change)
        do {
            try store.record(
                VaultJournalEntry(
                    at: now(), changeID: change.id, event: event, path: change.path, actor: "assistant",
                    beforeHash: change.beforeHash, afterHash: change.afterHash))
            try store.save(changes)
        } catch {
            changes = previous
            Log.assistant.error("A vault change could not be recorded: \(Log.code(error), privacy: .public)")
            storageError = "The Assistant's change history could not be saved."
            throw ToolFailure("The change could not be recorded in the app's audit journal, so nothing was written.")
        }
    }

    private func record(_ change: VaultChange, _ event: VaultJournalEntry.Event, actor: String) {
        let entry = VaultJournalEntry(
            at: now(), changeID: change.id, event: event, path: change.path, actor: actor,
            beforeHash: change.beforeHash, afterHash: change.afterHash)
        do {
            try store.record(entry)
        } catch {
            Log.assistant.error("The vault journal could not be written: \(Log.code(error), privacy: .public)")
            storageError = "The Assistant's change journal could not be written."
        }
    }

    private func persist() {
        do {
            try store.save(changes)
            // Memory holds no more history than the file does.
            changes = VaultChangeStore.kept(changes)
        } catch {
            Log.assistant.error("The vault change queue could not be saved: \(Log.code(error), privacy: .public)")
            storageError = "The Assistant's change history could not be saved."
        }
    }
}

extension VaultChanges {
    // MARK: Targets

    /// An exact, visible, in-scope Markdown path whose folder exists and is not the vault root, or, for a change
    /// carrying `createsFolder`, whose missing folder has that name inside an existing folder that is not the root.
    /// With `change`, the selected vault must be the one it was proposed in.
    private func target(_ path: String, for change: VaultChange? = nil, createsFolder: String? = nil) throws -> (
        NoteVault, VaultReadPolicy.Allowed
    ) {
        let vault: NoteVault
        if let change {
            vault = try selectedVault(for: change)
        } else {
            guard let selected = self.vault() else { throw ToolFailure("No vault is selected and authorized.") }
            vault = selected
        }
        let allowed: VaultReadPolicy.Allowed
        do {
            allowed = try VaultReadPolicy.resolve(path, root: vault.root, scope: scope)
        } catch let failure as ToolFailure {
            throw ToolFailure(failure.message.replacingOccurrences(of: "was not read", with: "can't be changed"))
        }
        guard allowed.url.pathExtension.lowercased() == "md" else {
            throw ToolFailure("Only Markdown notes (.md) can be written.")
        }
        let parent = allowed.url.deletingLastPathComponent()
        let creatable = (createsFolder ?? change?.createsFolder).map { name in
            parent.lastPathComponent == name && !Self.isFolder(parent)
                && parent.deletingLastPathComponent().standardized != vault.root.standardized
                && Self.isFolder(parent.deletingLastPathComponent())
        }
        guard parent.standardized != vault.root.standardized, Self.isFolder(parent) || creatable == true else {
            throw ToolFailure("Notes go in an existing folder inside the vault, never the vault root.")
        }
        return (vault, allowed)
    }

    // MARK: Recovery

    /// Settle the selected vault's waiting changes against their notes, for a quit between writing a note and
    /// saving the queue: a note that already holds a change's `after` text marks it applied, one still at `before`
    /// keeps it waiting, and anything else is listed in `needsRecovery`, never resolved here. Only the selected
    /// vault's changes are listed; another vault's are checked again once it is selected. Applied changes to
    /// existing notes already restored to `before` are settled as undone without writing their notes.
    func reconcile() {
        needsRecovery = [:]
        guard !needsHistoryReload, let vault = vault(), Self.isFolder(vault.root) else { return }
        let vaultID = Self.identity(of: vault)
        for change in changes where change.vault == vaultID {
            if change.status == .pending {
                settle(change, in: vault)
            } else if change.canUndo {
                settleUndo(change, in: vault)
            }
        }
    }

    /// A restored existing note needs only bookkeeping, never another note write. Preserve applied metadata
    /// and reuse the surviving audit line when the quit happened between journaling and saving the queue.
    @discardableResult
    private func settleUndo(_ change: VaultChange, in vault: NoteVault, actor: String = "recovery") -> Bool {
        guard change.canUndo,
            let allowed = try? target(change.path, for: change).1,
            let state = try? Self.noteState(of: change, at: allowed, in: vault), state == .before
        else { return false }
        let journaled = store.undoneEntry(for: change)
        var undone = change
        undone.status = .undone
        undone.updatedAt = journaled?.at ?? now()
        upsert(undone)
        if journaled == nil { record(undone, .undone, actor: actor) }
        persist()
        return true
    }

    /// True when the note already holds `change`, which is then recorded as applied, with the journal's time and
    /// actor when its `applied` line was written before the quit, otherwise journaled by `actor`: `recovery` when
    /// found while reconciling, or whoever applies it now. A note that can't be read leaves it as it is.
    @discardableResult
    private func settle(_ change: VaultChange, in vault: NoteVault, actor: String = "recovery") -> Bool {
        guard let allowed = try? target(change.path, for: change).1,
            let state = try? Self.noteState(of: change, at: allowed, in: vault)
        else { return false }
        needsRecovery[change.id] = state == .neither ? Self.recoveryReason : nil
        guard state == .after else { return false }
        let journaled = store.appliedEntry(for: change)
        var applied = change
        applied.status = .applied
        applied.autoApplied = (journaled?.actor ?? actor) == "policy"
        applied.appliedAt = journaled?.at ?? now()
        applied.updatedAt = now()
        upsert(applied)
        if journaled == nil { record(applied, .applied, actor: actor) }
        persist()
        return true
    }

    /// The change already waiting for the note at `path`, unless the note shows it was applied before a quit, or
    /// changed since it was proposed (that change is marked failed).
    private func waiting(at path: String, in vault: NoteVault, onDisk: String?) -> VaultChange? {
        let vaultID = Self.identity(of: vault)
        guard let queued = pending.first(where: { $0.path == path && $0.vault == vaultID }), !settle(queued, in: vault)
        else { return nil }
        guard Self.sameBytes(queued.before, onDisk) else {
            fail(queued.id, reason: "The note changed in the vault after this change was proposed.")
            return nil
        }
        return queued
    }

    /// The selected vault when it is reachable and is the one `change` was proposed in; otherwise the error names
    /// the vault to select, and the change is left as it is.
    private func selectedVault(for change: VaultChange) throws -> NoteVault {
        guard let home = change.vault else {
            throw ToolFailure("This change does not record its vault, so it can't be applied or undone. Reject it.")
        }
        let place = (home as NSString).abbreviatingWithTildeInPath
        guard let vault = vault(), Self.isFolder(vault.root) else {
            throw ToolFailure("No vault is available. Choose the vault at \(place) to apply or undo this change.")
        }
        guard Self.identity(of: vault) == home else {
            throw ToolFailure("This change belongs to the vault at \(place). Choose that vault to apply or undo it.")
        }
        return vault
    }
}
