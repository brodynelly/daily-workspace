import AppKit
import Foundation

/// Keys and actions for the Daily screen. `a` adds to today's note (Tab picks the section), `f` starts a fleeting
/// inbox note; Return in the composer shows the exact change and `y` (or Return) saves it.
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

    func loadDailyPreview() {
        guard let model, currentRoute == .daily else { return }
        daily.loadPreview(selectedDailyEntry, model: model)
    }

    func confirmDailyReview() {
        guard let model, let path = daily.confirm(model: model) else { return }
        updateRows()
        if let index = rows.firstIndex(where: { $0.id == "daily:\(path)" }) { select(index) }
        loadDailyPreview()
    }

    func openDailyEntryInNotes() {
        guard let model, let entry = selectedDailyEntry, entry.exists else { return }
        model.openNote(entry.id)
        open(.notes)
    }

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

    /// Text typed into a focused panel field: the Daily composer, then the workspace page's fields.
    func handleTextFieldKey(keyCode: UInt16, characters: String, modifiers: NSEvent.ModifierFlags) -> Bool? {
        handleDailyTextKey(keyCode: keyCode, modifiers: modifiers)
            ?? handleWorkspaceTextKey(keyCode: keyCode, characters: characters, modifiers: modifiers)
    }

    private var dailyActive: Bool {
        currentRoute == .daily && workspacePath == nil && sessionPage == nil && !aiPopup.isVisible && !palette.isVisible
    }

    private func handleDailyTextKey(keyCode: UInt16, modifiers: NSEvent.ModifierFlags) -> Bool? {
        guard dailyActive, daily.isTyping, let model else { return nil }
        switch keyCode {
        case 53: daily.cancel()
        case 36, 76:
            // ⌥↵ and ⇧↵ insert a new line.
            guard modifiers.isDisjoint(with: [.option, .shift]) else { return false }
            daily.prepareReview(model: model)
        case 48 where daily.composing == .fleeting: daily.editingTitle.toggle()
        case 48 where daily.composing == .today: daily.cycleSection()
        default: return false
        }
        return true
    }

    private static let dailyKeys: [Character: @MainActor (QuickPanelController) -> Void] = [
        "a": { panel in
            guard panel.daily.unavailable == nil || !panel.daily.entries.isEmpty else { return }
            panel.daily.begin(.today)
        },
        "i": { panel in
            guard panel.daily.unavailable == nil || !panel.daily.entries.isEmpty else { return }
            panel.daily.begin(.today)
        },
        "f": { panel in
            guard panel.daily.unavailable == nil || !panel.daily.entries.isEmpty else { return }
            panel.daily.begin(.fleeting)
        },
        "J": { $0.daily.scrollPreview(by: 3) }, "K": { $0.daily.scrollPreview(by: -3) },
        "l": { $0.openDailyEntryInNotes() }, "e": { $0.openDailyEntryInNotes() },
        "o": { $0.openDailyEntryInKitty() }, "O": { $0.openDailyEntryInObsidian() },
        "?": { $0.askAboutDailyNote() },
        "t": { panel in
            panel.select(0)
            panel.loadDailyPreview()
        },
    ]

    /// Daily screen keys outside the composer; `nil` leaves j/k, gg/G, h, r, q and the rest to the panel.
    func handleDailyKey(keyCode: UInt16, characters: String, modifiers: NSEvent.ModifierFlags) -> Bool? {
        guard dailyActive, focusedPane != "command", modifiers.isDisjoint(with: [.command, .option]) else {
            return nil
        }
        let key = characters.count == 1 ? characters.first : nil
        if daily.review != nil { return handleDailyReviewKey(keyCode: keyCode, key: key) }
        if modifiers.contains(.control) {
            let lines: [Character: Int] = ["d": 15, "u": -15, "e": 1, "y": -1]
            guard let key, let step = lines[key] else { return nil }
            daily.scrollPreview(by: step)
            return true
        }
        switch keyCode {
        case 36, 76: openDailyEntryInNotes()
        case 121: daily.scrollPreview(by: 15)
        case 116: daily.scrollPreview(by: -15)
        default:
            guard let key, let action = Self.dailyKeys[key] else { return nil }
            action(self)
        }
        return true
    }

    private func handleDailyReviewKey(keyCode: UInt16, key: Character?) -> Bool {
        if key == "y" || keyCode == 36 || keyCode == 76 {
            confirmDailyReview()
        } else if key == "n" || keyCode == 53 {
            daily.cancel()
        }
        return true
    }

    var dailyHints: [(String, String)]? {
        guard currentRoute == .daily, workspacePath == nil, sessionPage == nil, focusedPane != "command" else {
            return nil
        }
        if daily.review != nil { return [("y/↵", "Save"), ("n/esc", "Edit")] }
        if daily.isTyping {
            var tabHint: [(String, String)] = []
            if daily.composing == .fleeting {
                tabHint = [("tab", "Title/Body")]
            } else if !daily.sections.isEmpty {
                tabHint = [("tab", "Section")]
            }
            return [("↵", "Review"), ("⌥↵", "New line")] + tabHint + [("esc", "Cancel")]
        }
        return [
            ("j/k", "Move"), ("a", "Add to today"), ("f", "Fleeting note"), ("↵", "Open"),
            ("o", "Kitty daily"), ("O", "Obsidian"), ("J/K", "Scroll"), ("?", "Ask AI"), ("h", "Back"),
        ]
    }
}
