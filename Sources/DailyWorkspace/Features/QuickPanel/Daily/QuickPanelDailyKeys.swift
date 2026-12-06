import AppKit
import Foundation

/// Keys and actions for the Daily screen. `a` opens today's note in the popup note editor with the cursor in its
/// Daily Note section, `f` a new fleeting note in `00-inbox/`, and Return or `e` the selected note; each saves only on
/// ⌘S in the editor (`QuickPanelVaultNote`).
extension QuickPanelController {
    func loadDaily() {
        guard let model else { return }
        daily.load(model: model)
        updateRows()
        loadDailyPreview()
    }

    var selectedDailyEntry: QuickPanelDaily.Entry? {
        rows.indices.contains(selectedIndex) ? daily.entry(forRowID: rows[selectedIndex].id) : nil
    }

    /// - Parameter reload: false from the Daily view's selection task, which only reads a note not already shown.
    func loadDailyPreview(reload: Bool = true) {
        guard let model, currentRoute == .daily else { return }
        daily.loadPreview(selectedDailyEntry, model: model, reload: reload)
    }

    // MARK: Note editor

    /// `a` and ⌘K Add to Today's Note: the whole of today's note, or a new one at the resolver's path.
    func openTodayNote() {
        presentVaultNote { try QuickPanelVaultNote.today(model: $0, services: $1) }
    }

    /// `f` and ⌘K New Fleeting Note.
    func newFleetingNote() {
        presentVaultNote { try QuickPanelVaultNote.fleeting(model: $0, services: $1) }
    }

    /// Return, `e` and `l`: the selected Daily row's note. Only today's note can be missing; it opens as `a` does.
    func editSelectedDailyEntry() {
        guard let entry = selectedDailyEntry else { return }
        guard entry.exists else { return openTodayNote() }
        let kind: QuickPanelNoteDocument.Kind = entry.kind == .inbox ? .note : .dailyNote
        presentVaultNote {
            try QuickPanelVaultNote.open(entry.id, kind: kind, title: entry.title, model: $0, services: $1)
        }
    }

    /// Opens the note made by `make` in the popup and hides the panel so the popup is key, or says why not.
    private func presentVaultNote(
        _ make: (AppModel, QuickPanelVaultNote.Services) throws -> QuickPanelNoteDocument
    ) {
        guard let model else { return }
        var services = QuickPanelVaultNote.Services(recovery: daily.recovery(model))
        if let copy = daily.copyText { services.copy = copy }
        services.saved = { [weak self] path in self?.vaultNoteSaved(path) }
        do {
            let document = try make(model, services)
            reportError(nil)
            hide(restoreFocus: false)
            daily.presentNote(document)
        } catch {
            reportError(error.localizedDescription)
        }
    }

    /// After a popup save reached disk: the rest of the app sees the new text, and Daily lists and shows it.
    private func vaultNoteSaved(_ path: String) {
        guard let model else { return }
        model.preferences.rememberRecent(path)
        model.assistantContext.invalidateNotes()
        model.document.checkExternalChange()
        daily.load(model: model)
        guard currentRoute == .daily else { return }
        updateRows()
        if let index = rows.firstIndex(where: { $0.id == "daily:\(path)" }) { select(index) }
        loadDailyPreview()
    }

    /// `activateSelected` on Daily. Rows carry no action, so Return (in the search field too) and Open selection edit
    /// the selected note. False off Daily and for the alternate and remove actions, which Daily rows don't have.
    func activateDailyRow(alternate: Bool, remove: Bool) -> Bool {
        guard onDailyScreen, !alternate, !remove else { return false }
        editSelectedDailyEntry()
        return true
    }

    /// The Daily screen itself, not a workspace or session page opened over it.
    var onDailyScreen: Bool { currentRoute == .daily && workspacePath == nil && sessionPage == nil }

    /// ⌘K entries that open the note editor from any page. The keys show only where they do this (Daily).
    var notePaletteItems: [QuickPanelPaletteItem] {
        let onDaily = onDailyScreen
        return [
            .init(
                id: "note:today", title: "Add to Today's Note", symbol: "calendar.badge.plus", keys: onDaily ? "a" : ""
            ) { [weak self] in self?.openTodayNote() },
            .init(
                id: "note:fleeting", title: "New Fleeting Note", symbol: "square.and.pencil", keys: onDaily ? "f" : ""
            ) { [weak self] in self?.newFleetingNote() },
        ]
    }

    // MARK: Other editors

    func openDailyEntryInObsidian() {
        guard let entry = selectedDailyEntry, entry.exists, let root = model?.vaultSession.vault?.root else { return }
        var components = URLComponents()
        components.scheme = "obsidian"
        components.host = "open"
        components.queryItems = [.init(name: "path", value: root.appendingPathComponent(entry.id).path)]
        guard let url = components.url else { return }
        hide(restoreFocus: false)
        NSWorkspace.shared.open(url)
    }

    /// `o`: the selected note in the Neovim of the `daily` Kitty session.
    func openDailyEntryInKitty() {
        guard let entry = selectedDailyEntry, entry.exists, let root = model?.vaultSession.vault?.root else { return }
        let path = root.appendingPathComponent(entry.id).path
        let editor = QuickPanelKittyEditor(dotfiles: dotfilesDirectory)
        Task {
            do {
                try await editor.open(path)
                hide(restoreFocus: false)
                try activateKitty()
            } catch {
                reportError(error.localizedDescription)
            }
        }
    }

    private func activateKitty() throws {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "net.kovidgoyal.kitty"),
            NSWorkspace.shared.open(url)
        else { throw QuickPanelDataActionError.unavailable }
    }

    /// `?` on the Daily screen: the selected note's path goes with the next question as navigation metadata; the
    /// Assistant reads the note itself through its own read-only, scope-checked tools.
    func askAboutDailyNote() {
        guard let entry = selectedDailyEntry, entry.exists else {
            toggleAIPopup()
            return
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        let quoted = (try? encoder.encode(entry.id)).flatMap { String(bytes: $0, encoding: .utf8) } ?? "\"\""
        let text =
            "Page focus (navigation metadata, not evidence):\nQuick Panel Daily screen\nNote path: \(quoted)\n"
            + "Read this note with your read-only tools before answering; cite it by path."
        attachToNextQuestion(
            AssistantPageFocus(title: "Note", detail: "Note path: \(quoted)", contextText: text),
            name: entry.title)
    }

    /// Text typed into a focused panel field: the workspace page's fields.
    func handleTextFieldKey(keyCode: UInt16, characters: String, modifiers: NSEvent.ModifierFlags) -> Bool? {
        handleWorkspaceTextKey(keyCode: keyCode, characters: characters, modifiers: modifiers)
    }

    private var dailyActive: Bool {
        currentRoute == .daily && workspacePath == nil && sessionPage == nil && !aiPopup.isVisible && !palette.isVisible
    }

    private static let dailyKeys: [Character: @MainActor (QuickPanelController) -> Void] = [
        "a": { $0.openTodayNote() }, "i": { $0.openTodayNote() }, "f": { $0.newFleetingNote() },
        "e": { $0.editSelectedDailyEntry() }, "l": { $0.editSelectedDailyEntry() },
        "J": { $0.daily.scrollPreview(by: 3) }, "K": { $0.daily.scrollPreview(by: -3) },
        "o": { $0.openDailyEntryInKitty() }, "O": { $0.openDailyEntryInObsidian() },
        "?": { $0.askAboutDailyNote() },
        "t": { panel in
            panel.select(0)
            panel.loadDailyPreview()
        },
    ]

    /// Daily screen keys; `nil` leaves j/k, gg/G, h, r, q and the rest to the panel.
    func handleDailyKey(keyCode: UInt16, characters: String, modifiers: NSEvent.ModifierFlags) -> Bool? {
        guard dailyActive, focusedPane != "command", modifiers.isDisjoint(with: [.command, .option]) else {
            return nil
        }
        let key = characters.count == 1 ? characters.first : nil
        if modifiers.contains(.control) {
            let lines: [Character: Int] = ["d": 15, "u": -15, "e": 1, "y": -1]
            guard let key, let step = lines[key] else { return nil }
            daily.scrollPreview(by: step)
            return true
        }
        switch keyCode {
        case 36, 76: editSelectedDailyEntry()
        case 121: daily.scrollPreview(by: 15)
        case 116: daily.scrollPreview(by: -15)
        default:
            guard let key, let action = Self.dailyKeys[key] else { return nil }
            action(self)
        }
        return true
    }

    /// Every label names what its key does on this screen (`handleDailyKey`, then the panel's vim keys). The editor's
    /// keys come first: a narrow footer keeps only the first few.
    var dailyHints: [(String, String)]? {
        guard onDailyScreen else { return nil }
        if focusedPane == "command" {
            // Return in the search field edits the selected note too (`activateSelected`).
            return [("↑/↓", "Select"), ("↵", "Edit"), ("esc", query.isEmpty ? "Close search" : "Clear search")]
        }
        return [
            ("↵", "Edit"), ("a", "Add to today"), ("f", "Fleeting note"), ("j/k", "Move"), ("o", "Kitty daily"),
            ("O", "Obsidian"), ("J/K", "Scroll"), ("?", "Ask AI"), ("h", "Back"),
        ]
    }
}
