import AppKit

/// The bottom toolbar's format buttons, Raycast Notes order. Each toggles on the selection or the caret's line.
enum QuickPanelNoteTool: CaseIterable, Identifiable {
    case heading, bold, italic, strike, link, code, bulletList, checklist, quote

    var id: Self { self }

    var title: String {
        switch self {
        case .heading: "Heading"
        case .bold: "Bold"
        case .italic: "Italic"
        case .strike: "Strikethrough"
        case .link: "Link"
        case .code: "Code"
        case .bulletList: "Bulleted List"
        case .checklist: "Checklist"
        case .quote: "Quote"
        }
    }

    /// The shortcut shown in the button's help.
    var keys: String {
        switch self {
        case .bold: "⌘B"
        case .italic: "⌘I"
        case .strike: "⇧⌘X"
        case .code: "⌘E"
        case .heading, .link, .bulletList, .checklist, .quote: ""
        }
    }

    /// The SF Symbol; the heading button draws an "H" instead.
    var symbol: String? {
        switch self {
        case .heading: nil
        case .bold: "bold"
        case .italic: "italic"
        case .strike: "strikethrough"
        case .link: "link"
        case .code: "chevron.left.forwardslash.chevron.right"
        case .bulletList: "list.bullet"
        case .checklist: "checklist"
        case .quote: "text.quote"
        }
    }

    func change(in text: String, selection: NSRange) -> QuickPanelNoteChange {
        switch self {
        case .heading: QuickPanelNoteFormat.cycleHeading(in: text, selection: selection)
        case .bold: QuickPanelNoteFormat.toggle(.bold, in: text, selection: selection)
        case .italic: QuickPanelNoteFormat.toggle(.italic, in: text, selection: selection)
        case .strike: QuickPanelNoteFormat.toggle(.strike, in: text, selection: selection)
        case .link: QuickPanelNoteFormat.toggleLink(in: text, selection: selection)
        case .code: QuickPanelNoteFormat.toggle(.code, in: text, selection: selection)
        case .bulletList: QuickPanelNoteFormat.toggle(.bullet, in: text, selection: selection)
        case .checklist: QuickPanelNoteFormat.toggle(.checklist, in: text, selection: selection)
        case .quote: QuickPanelNoteFormat.toggle(.quote, in: text, selection: selection)
        }
    }
}

/// One row of the ⌘K actions panel.
struct QuickPanelNoteActionItem: Identifiable {
    let id: String
    let title: String
    let symbol: String
    var keys = ""
    var group = "Note"
    var isDestructive = false
    var isEnabled = true
    let perform: @MainActor () -> Void
}

/// Key caps such as "⇧⌘R" matched against a key event. Only ⌘ or ⌃ combinations count, so an owner's action can
/// never take plain typing.
enum QuickPanelNoteShortcut {
    static func matches(_ keys: String, key: String, modifiers: NSEvent.ModifierFlags) -> Bool {
        var required: NSEvent.ModifierFlags = []
        var rest = ""
        for character in keys {
            switch character {
            case "⌘": required.insert(.command)
            case "⇧": required.insert(.shift)
            case "⌥": required.insert(.option)
            case "⌃": required.insert(.control)
            default: rest.append(character)
            }
        }
        guard required.contains(.command) || required.contains(.control), !rest.isEmpty else { return false }
        return required == modifiers.intersection([.command, .shift, .option, .control])
            && rest.lowercased() == key.lowercased()
    }
}

extension QuickPanelNoteEditor {
    /// Save, Copy Note, Copy Path, Find, the document's own actions, then Close.
    var actionItems: [QuickPanelNoteActionItem] {
        var items: [QuickPanelNoteActionItem] = [
            .init(
                id: "save", title: "Save", symbol: "square.and.arrow.down", keys: "⌘S", isEnabled: document.canSave
            ) { [weak self] in self?.save() },
            .init(id: "copyNote", title: "Copy Note", symbol: "doc.on.doc", keys: "⇧⌘C") { [weak self] in
                self?.copyNote()
            },
            .init(id: "copyPath", title: "Copy Path", symbol: "link") { [weak self] in self?.copyPath() },
            .init(id: "find", title: "Find in Note", symbol: "magnifyingglass", keys: "⌘F") { [weak self] in
                self?.find()
            },
        ]
        items += document.actions.map { action in
            QuickPanelNoteActionItem(
                id: "document:\(action.id)", title: action.title,
                symbol: action.isDestructive ? "exclamationmark.triangle" : "bolt", keys: action.keys,
                group: "Actions", isDestructive: action.isDestructive
            ) { Task { await action.perform() } }
        }
        items.append(
            .init(id: "close", title: "Close", symbol: "xmark", keys: "⌘W", group: "Window") { [weak self] in
                self?.requestClose()
            })
        return items
    }

    /// The actions whose title, keys or group hold every typed word.
    var visibleActions: [QuickPanelNoteActionItem] {
        let words = actionsQuery.lowercased().split(separator: " ")
        guard !words.isEmpty else { return actionItems }
        return actionItems.filter { item in
            let haystack = "\(item.title) \(item.keys) \(item.group)".lowercased()
            return words.allSatisfy { haystack.contains($0) }
        }
    }

    func toggleActions() {
        slash = nil
        actionsQuery = ""
        actionsVisible.toggle()
        if !actionsVisible { focusBody() }
    }

    func performAction(_ item: QuickPanelNoteActionItem) {
        actionsVisible = false
        focusBody()
        if item.isEnabled { item.perform() }
    }

    /// The popup's key monitor: returns true when the key was handled here and must not reach the text view or
    /// the menu bar. Typing passes through. An IME composition in any field keeps every key but ⌘S and ⌘W, which
    /// commit it first and are always the popup's, never the app menu's Save Note or Close.
    func handleKey(keyCode: UInt16, characters: String, modifiers: NSEvent.ModifierFlags) -> Bool {
        let flags = modifiers.intersection([.command, .shift, .option, .control])
        let key = characters.lowercased()
        let responder = textView.window?.firstResponder as? NSTextView
        if let responder, responder.hasMarkedText() {
            guard flags == .command, key == "s" || key == "w" else { return false }
            responder.unmarkText()
            responder.inputContext?.discardMarkedText()
        }
        let bodyFocused = responder === textView
        if pending != nil { return handleAskKey(keyCode: keyCode, key: key, flags: flags) }
        if actionsVisible { return handleActionsKey(keyCode: keyCode, characters: characters, flags: flags) }
        if handleShortcut(key: key, flags: flags, bodyFocused: bodyFocused) { return true }
        if slash != nil, bodyFocused, flags.isEmpty || flags == .shift { return handleSlashKey(keyCode) }
        guard keyCode == 53 else { return false }
        handleEscape()
        return true
    }

    /// ↑/↓ move through the `/` menu, Return or Tab chooses, Esc closes it and keeps what was typed.
    private func handleSlashKey(_ keyCode: UInt16) -> Bool {
        switch keyCode {
        case 126: moveSlashSelection(by: -1)
        case 125: moveSlashSelection(by: 1)
        case 36, 76, 48:
            let matches = slashMatches
            if let state = slash, matches.indices.contains(state.selected) { choose(matches[state.selected]) }
        case 53: slash = nil
        default: return false
        }
        return true
    }

    /// The popup's own shortcuts, then the document's. Format shortcuts apply only while the body has focus.
    private func handleShortcut(key: String, flags: NSEvent.ModifierFlags, bodyFocused: Bool) -> Bool {
        let commands: [String: @MainActor () -> Void] = [
            "⌘s": { self.save() }, "⌘k": { self.toggleActions() }, "⌘w": { self.requestClose() },
            "⌘f": { self.find() }, "⌘g": { self.find(.nextMatch) }, "⇧⌘g": { self.find(.previousMatch) },
            "⇧⌘c": { self.copyNote() },
        ]
        let format: [String: QuickPanelNoteTool] = ["⌘b": .bold, "⌘i": .italic, "⌘e": .code, "⇧⌘x": .strike]
        let stroke = (flags == [.command, .shift] ? "⇧⌘" : flags == .command ? "⌘" : "") + key
        if let command = commands[stroke] {
            command()
        } else if bodyFocused, let tool = format[stroke] {
            perform(tool)
        } else {
            return matchesDocumentAction(key: key, flags: flags)
        }
        return true
    }

    private func matchesDocumentAction(key: String, flags: NSEvent.ModifierFlags) -> Bool {
        guard
            let action = document.actions.first(where: {
                QuickPanelNoteShortcut.matches($0.keys, key: key, modifiers: flags)
            })
        else { return false }
        Task { await action.perform() }
        return true
    }

    /// While the ask is up it owns the keyboard: Return or ⌘S saves, ⌘D or ⌘⌫ discards, Esc keeps editing and
    /// ⌘Q goes on to the app, whose quit asks again.
    private func handleAskKey(keyCode: UInt16, key: String, flags: NSEvent.ModifierFlags) -> Bool {
        switch keyCode {
        case 53: resolve(.keepEditing)
        case 36, 76: resolve(.save)
        case 51 where flags == .command: resolve(.discard)
        default:
            guard flags == .command else { break }
            if key == "s" { resolve(.save) }
            if key == "d" { resolve(.discard) }
            if key == "q" { return false }
        }
        return true
    }

    /// While the actions panel is up it owns the keyboard, as the Quick Panel's ⌘K panel does.
    private func handleActionsKey(keyCode: UInt16, characters: String, flags: NSEvent.ModifierFlags) -> Bool {
        let items = visibleActions
        switch keyCode {
        case 53: toggleActions()
        case 125, 48: moveActionSelection(by: 1, count: items.count)
        case 126: moveActionSelection(by: -1, count: items.count)
        case 36, 76:
            if items.indices.contains(actionsSelection) { performAction(items[actionsSelection]) }
        case 51, 117:
            if !actionsQuery.isEmpty { actionsQuery.removeLast() }
        default:
            return handleActionsTyping(characters: characters, flags: flags)
        }
        return true
    }

    /// Typing filters the actions; ⌘K closes the panel and other shortcuts close it and run.
    private func handleActionsTyping(characters: String, flags: NSEvent.ModifierFlags) -> Bool {
        guard flags.contains(.command) || flags.contains(.control) else {
            if characters.unicodeScalars.allSatisfy({ $0.value >= 32 && $0.value < 0xF700 }) {
                actionsQuery += characters
            }
            return true
        }
        if flags == .command && characters.lowercased() == "k" {
            toggleActions()
            return true
        }
        actionsVisible = false
        return handleShortcut(key: characters.lowercased(), flags: flags, bodyFocused: false)
    }

    private func moveActionSelection(by offset: Int, count: Int) {
        guard count > 0 else { return }
        actionsSelection = (actionsSelection + offset + count) % count
    }
}

extension QuickPanelNoteEditor {
    func save() {
        Task { await document.save() }
    }

    func copyNote() { copy(document.text, confirming: "Copied note") }

    func copyPath() { copy(document.location, confirming: "Copied path") }

    private func copy(_ string: String, confirming message: String) {
        pasteboard.clearContents()
        pasteboard.setString(string, forType: .string)
        flash = message
        flashTask?.cancel()
        flashTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(1600))
            guard !Task.isCancelled else { return }
            self?.flash = nil
        }
    }

    func find(_ action: NSTextFinder.Action = .showFindInterface) {
        focusBody()
        let item = NSMenuItem()
        item.tag = action.rawValue
        textView.performTextFinderAction(item)
    }

    /// A toolbar button or format shortcut, applied to the body's selection as one undo step.
    func perform(_ tool: QuickPanelNoteTool) {
        slash = nil
        textView.apply(tool.change(in: textView.string, selection: textView.selectedRange()))
        focusBody()
    }
}
