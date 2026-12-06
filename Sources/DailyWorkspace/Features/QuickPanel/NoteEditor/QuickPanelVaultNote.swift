import AppKit
import Combine
import DailyCore
import Foundation

/// A vault note open in the popup editor (owner, 2026-12-05: ⌘S saves, the exact path always shown): where it is,
/// the snapshot it was read at, and the only save that may reach it. Keeps the vault safety invariants (AGENTS.md):
/// 1. A save writes exactly the editor's text, the loaded bytes plus the user's edits: `NoteVault.decode` kept a
///    byte-order mark, CRLF and a missing final newline on load, and `Data(text.utf8)` writes them back unchanged.
/// 2. An existing note is saved only through `NoteVault.save(_:to:expecting:)` against the snapshot it was read at
///    (or last saved as); a new note is only created, never written over (`NoteVault.create`).
/// 3. Nothing is deleted, renamed or moved; a note that is not UTF-8 is refused on load.
/// 4. Paths resolve through `NoteVault.resolve`, and every save re-checks `VaultScope.standard` plus the
///    file-system half (symbolic links, nested repositories) through `NoteDocument.writeRefusal`.
/// 5. Reload from Disk keeps the user's text in the recovery folder first and reloads only when that worked.
/// 6. The save returns `.saved` only after the write returned.
@MainActor
final class QuickPanelVaultNote {
    /// What a vault note needs besides the vault: where Reload from Disk keeps the user's text, the pasteboard for
    /// Copy My Version, and who refreshes after a save.
    struct Services {
        var recovery: RecoveryStoring
        var copy: @MainActor (String) -> Void = { text in
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        }
        /// Called with the note's vault-relative path once a save is on disk.
        var saved: @MainActor (String) -> Void = { _ in }
    }

    /// What the next ⌘S does.
    private enum Target {
        /// An existing note, as read (or last saved) at this snapshot.
        case file(FileSnapshot)
        /// A daily note that did not exist: created only at the resolver's path for this date, and only if it still
        /// does not exist.
        case newDaily(Date)
        /// A new fleeting note: created only at `00-inbox/<slug of the title>.md`, never over an existing file.
        case newFleeting
    }

    typealias Outcome = QuickPanelNoteDocument.SaveOutcome

    static let changedOnDisk = "Changed on disk since you opened it"
    static let removedFromDisk = "Removed from disk since you opened it"

    private let model: AppModel
    private let vault: NoteVault
    private let services: Services
    private var path: String
    private var target: Target
    private weak var document: QuickPanelNoteDocument?
    private var titleWatch: AnyCancellable?

    private init(model: AppModel, vault: NoteVault, services: Services, path: String, target: Target) {
        self.model = model
        self.vault = vault
        self.services = services
        self.path = path
        self.target = target
    }

    // MARK: Opening

    /// Today's daily note, whole and exactly as read, with the cursor at the end of its `## Daily Note` section (or
    /// the end of the note). When it does not exist yet, the text a new daily note starts with (the rendered
    /// template, as Notes and capture create it); nothing is written until ⌘S. Throws a reason to show instead.
    static func today(model: AppModel, services: Services, now: Date = Date()) throws -> QuickPanelNoteDocument {
        let vault = try availableVault(model)
        // DailyNoteResolver.resolve ends in checkDestination: never the vault root, never outside the standard scope.
        let resolution = try model.resolveDailyNote(for: now)
        let path = resolution.path
        // The file-system half of the write scope, decided before anything in the note is read.
        if let refusal = NoteDocument.writeRefusal(for: path, in: vault) { throw VaultError.io(refusal) }
        if vault.exists(try vault.resolve(relativePath: path)) {
            return try open(path, kind: .dailyNote, title: "Today", model: model, services: services)
        }
        if let hold = editorHold(path, model: model) { throw VaultError.io(hold) }
        let text = AppModel.newDailyNoteText(for: resolution, in: vault, date: now)
        let note = QuickPanelVaultNote(
            model: model, vault: vault, services: services, path: path, target: .newDaily(now))
        return note.makeDocument(
            kind: .dailyNote, title: "Today", text: text,
            cursor: QuickPanelDaily.cursor(afterSection: QuickPanelDaily.defaultSection, in: text))
    }

    /// An existing vault note, editable only inside `VaultScope.standard` (with no symbolic link or nested
    /// repository on the way); otherwise throws why.
    static func open(
        _ path: String, kind: QuickPanelNoteDocument.Kind, title: String, model: AppModel, services: Services
    ) throws -> QuickPanelNoteDocument {
        let vault = try availableVault(model)
        guard (path as NSString).pathExtension.lowercased() == "md" else {
            throw VaultError.io("Only Markdown notes open in the note editor.")
        }
        // The exclusion policy decides before anything is read.
        if let refusal = NoteDocument.writeRefusal(for: path, in: vault) { throw VaultError.io(refusal) }
        if let hold = editorHold(path, model: model) { throw VaultError.io(hold) }
        let url = try vault.resolve(relativePath: path)
        guard vault.exists(url) else { throw VaultError.io("\(path) is no longer in the vault.") }
        let loaded = try vault.load(url)
        let note = QuickPanelVaultNote(
            model: model, vault: vault, services: services, path: path, target: .file(loaded.snapshot))
        let cursor =
            kind == .dailyNote
            ? QuickPanelDaily.cursor(afterSection: QuickPanelDaily.defaultSection, in: loaded.text)
            : loaded.text.utf16.count
        return note.makeDocument(kind: kind, title: title, text: loaded.text, cursor: cursor)
    }

    /// A new fleeting note in `00-inbox/`, named by its title (the header's path follows the title as it is typed)
    /// and pre-filled in the vault's capture shape with the cursor after it.
    static func fleeting(model: AppModel, services: Services, now: Date = Date()) throws -> QuickPanelNoteDocument {
        let vault = try availableVault(model)
        let folder = QuickPanelDaily.inboxFolder
        if let refusal = NoteDocument.writeRefusal(for: "\(folder)/note.md", in: vault) {
            throw VaultError.io(refusal)
        }
        let folderPath = try vault.resolve(relativePath: folder).path
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folderPath, isDirectory: &isFolder), isFolder.boolValue
        else { throw VaultError.io("This vault has no \(folder) folder for fleeting notes.") }
        let daily = try? model.resolveDailyNote(for: now).path
        let text = QuickPanelDaily.fleetingNote(title: "", dailyPath: daily, now: now)
        let note = QuickPanelVaultNote(model: model, vault: vault, services: services, path: "", target: .newFleeting)
        let document = note.makeDocument(
            kind: .fleetingNote, title: "", titleIsEditable: true, text: text, cursor: text.utf16.count)
        note.titleWatch = document.$title.sink { [weak note] title in note?.titleChanged(title) }
        return document
    }

    /// `00-inbox/<slug>.md` for a fleeting note's title, or nil when the title has no letters.
    static func fleetingPath(_ title: String) -> String? {
        QuickPanelDaily.slug(title.trimmingCharacters(in: .whitespacesAndNewlines)).map {
            "\(QuickPanelDaily.inboxFolder)/\($0).md"
        }
    }

    private static func availableVault(_ model: AppModel) throws -> NoteVault {
        guard case .available = model.vaultSession.state, let vault = model.vaultSession.vault else {
            throw VaultError.io("Choose and authorize your Obsidian vault in Daily Workspace Settings → Vault.")
        }
        return vault
    }

    /// Why the main window's Notes editor blocks a write to `path`: it holds unsaved edits or a conflict there.
    private static func editorHold(_ path: String, model: AppModel) -> String? {
        guard model.document.relativePath == path, model.document.saveState != .clean else { return nil }
        return "\(path) has unsaved changes in Daily Workspace Notes. Save or resolve them there first."
    }

    private func makeDocument(
        kind: QuickPanelNoteDocument.Kind, title: String, titleIsEditable: Bool = false, text: String, cursor: Int
    ) -> QuickPanelNoteDocument {
        let isNew = if case .file = target { false } else { true }
        let document = QuickPanelNoteDocument(
            kind: kind, title: title, titleIsEditable: titleIsEditable,
            titlePlaceholder: titleIsEditable ? "Note title" : "", location: location, text: text,
            initialCursor: cursor, isNew: isNew, save: { [self] snapshot in save(snapshot) })
        self.document = document
        refreshActions()
        return document
    }

    /// The header's destination: the exact path, or the inbox folder while a fleeting note has no usable title.
    private var location: String { path.isEmpty ? "\(QuickPanelDaily.inboxFolder)/" : path }

    private var isUncreatedFleeting: Bool { if case .newFleeting = target { true } else { false } }

    /// Runs as the title changes (`$title` publishes before the property is set, so `document.title` is still the
    /// previous title). While the note is new, the path and the `# title` heading follow the title; the heading only
    /// while it still reads as the previous title, so a heading edited by hand is never overwritten. The editor shows
    /// the new text at once, so ⌘S still writes exactly what is on screen.
    private func titleChanged(_ title: String) {
        guard isUncreatedFleeting, let document, document.isNew else { return }
        path = Self.fleetingPath(title) ?? ""
        document.updateLocation(location)
        if let text = QuickPanelDaily.retitled(document.text, from: document.title, to: title) {
            document.text = text
        }
    }

    // MARK: Saving

    private func save(_ snapshot: QuickPanelNoteDocument.Snapshot) -> Outcome {
        guard case .available = model.vaultSession.state, model.vaultSession.vault?.root == vault.root else {
            return .failed("The vault changed since this note was opened. Nothing was written.")
        }
        switch target {
        case .file(let expected):
            return saveExisting(snapshot.text, expecting: expected)
        case .newDaily(let date):
            let resolved: String
            do {
                resolved = try model.resolveDailyNote(for: date).path
            } catch {
                return .failed("Nothing was written: \(error.localizedDescription)")
            }
            guard resolved == path else {
                return .failed("Daily notes now go to \(resolved), not \(path). Nothing was written.")
            }
            return create(
                snapshot.text, requireExistingParent: false,
                exists: "\(path) was created on disk since you opened it. Nothing was written; Reload from Disk.")
        case .newFleeting:
            guard let created = Self.fleetingPath(snapshot.title) else {
                return .failed("Give the note a title with letters first. Nothing was written.")
            }
            path = created
            return create(
                snapshot.text, requireExistingParent: true,
                exists: "\(created) already exists. Nothing was written; give the note another title.")
        }
    }

    private func saveExisting(_ text: String, expecting expected: FileSnapshot) -> Outcome {
        if let refusal = NoteDocument.writeRefusal(for: path, in: vault) ?? Self.editorHold(path, model: model) {
            return .failed(refusal)
        }
        do {
            let url = try vault.resolve(relativePath: path)
            target = .file(try vault.save(text, to: url, expecting: expected))
        } catch VaultError.conflict {
            return .conflict(Self.changedOnDisk)
        } catch VaultError.missing {
            return .conflict(Self.removedFromDisk)
        } catch {
            return .failed("Nothing was written: \(error.localizedDescription)")
        }
        didSave()
        return .saved(location: nil)
    }

    /// Creates the note at `path` only if nothing is there; `exists` says what to do when something is.
    private func create(_ text: String, requireExistingParent: Bool, exists: String) -> Outcome {
        if let refusal = NoteDocument.writeRefusal(for: path, in: vault) ?? Self.editorHold(path, model: model) {
            return .failed(refusal)
        }
        do {
            let url = try vault.resolve(relativePath: path)
            let created = try vault.create(url, initialText: text, requireExistingParent: requireExistingParent)
            target = .file(created.snapshot)
        } catch VaultError.alreadyExists {
            if case .newDaily = target { return .conflict(exists) }
            return .failed(exists)
        } catch VaultError.missing {
            return .failed("\((path as NSString).deletingLastPathComponent) doesn't exist. Nothing was written.")
        } catch {
            return .failed("Nothing was written: \(error.localizedDescription)")
        }
        if titleWatch != nil {
            // A created fleeting note's path and heading are fixed, so a title edit would be stored nowhere.
            titleWatch = nil
            document?.lockTitle()
        }
        didSave()
        return .saved(location: path)
    }

    private func didSave() {
        refreshActions()
        services.saved(path)
    }

    // MARK: ⌘K actions

    private func refreshActions() {
        guard let document else { return }
        var actions: [QuickPanelNoteDocument.Action] = []
        // A fleeting note that is not created yet has nothing on disk to reload; a new daily note may have appeared.
        if !isUncreatedFleeting {
            actions.append(
                .init(id: "reload", title: "Reload from Disk", keys: "", isDestructive: true) { [weak self] in
                    self?.reloadFromDisk()
                })
        }
        actions.append(
            .init(id: "copy", title: "Copy My Version", keys: "", isDestructive: false) { [weak self] in
                self?.copyMyVersion()
            })
        document.actions = actions
    }

    /// Reload from Disk: unsaved text goes to the recovery folder first, and the note is read again only when that
    /// worked. When keeping it fails, nothing is reloaded and the text stays in the editor.
    func reloadFromDisk() {
        guard let document else { return }
        if let refusal = NoteDocument.writeRefusal(for: path, in: vault) {
            return document.report(failure: refusal)
        }
        let url: URL
        do {
            url = try vault.resolve(relativePath: path)
        } catch {
            return document.report(failure: error.localizedDescription)
        }
        guard vault.exists(url) else {
            return document.report(failure: "\(path) isn't on disk, so there is nothing to reload.")
        }
        if document.isDirty {
            do {
                try services.recovery.stash(document.text, label: "my-version")
            } catch {
                return document.report(
                    failure: "Your text could not be kept in the recovery folder, so nothing was reloaded. "
                        + error.localizedDescription)
            }
        }
        do {
            let loaded = try vault.load(url)
            target = .file(loaded.snapshot)
            document.reload(title: document.title, text: loaded.text, location: path)
            refreshActions()
        } catch {
            document.report(failure: "Not reloaded: \(error.localizedDescription) Your text is still here.")
        }
    }

    /// Copy My Version: the editor's text, exactly, to the pasteboard.
    func copyMyVersion() {
        guard let document else { return }
        services.copy(document.text)
    }
}
