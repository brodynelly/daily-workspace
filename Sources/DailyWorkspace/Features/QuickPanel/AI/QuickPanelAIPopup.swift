import AppKit
import DailyCore
import Foundation

/// A model the selected provider's API reports.
struct QuickPanelModelOption: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
}

/// State for the Raycast-style AI chat popup over the quick panel. The conversation and draft are the
/// shared Assistant's; this only tracks which layer (chat, actions, model list) has the keyboard.
@MainActor
final class QuickPanelAIPopup: ObservableObject {
    enum Layer: Equatable { case chat, actions, models }
    /// The AI page's panes; ⌃h/⌃j/⌃k/⌃l move between them.
    enum Section: Equatable { case chats, conversation, ask }

    @Published private(set) var isVisible = false
    @Published var layer: Layer = .chat
    @Published var section: Section = .ask
    @Published var listQuery = "" { didSet { listIndex = 0 } }
    @Published var listIndex = 0
    @Published private(set) var models: [QuickPanelModelOption] = []
    @Published private(set) var modelsStatus: String?
    @Published var notice: String?
    /// The question the conversation is scrolled to (⌘[ / ⌘] or a click in QUESTIONS).
    @Published var focusedTurn: Int?
    /// Earlier chats this app run, newest first, and the selected CHATS row (0 is the current chat).
    @Published var chats: [AssistantConversation] = []
    @Published var chatIndex = 0
    private var modelsProvider: AssistantProvider?

    func open() {
        layer = .chat
        section = .ask
        focusedTurn = nil
        listQuery = ""
        notice = nil
        isVisible = true
    }

    func close() {
        isVisible = false
        layer = .chat
        listQuery = ""
    }

    func show(_ next: Layer) {
        layer = layer == next ? .chat : next
        listQuery = ""
    }

    func setModels(_ options: [QuickPanelModelOption], provider: AssistantProvider) {
        models = options
        modelsProvider = provider
        modelsStatus = options.isEmpty ? "The API returned no models" : nil
    }

    func setModelsStatus(_ status: String?) { modelsStatus = status }

    func needsModels(for provider: AssistantProvider) -> Bool { modelsProvider != provider || models.isEmpty }
}

/// One row in the popup's action or slash-command list.
struct QuickPanelAIAction: Identifiable {
    let id: String
    let title: String
    let symbol: String
    var keys = ""
    var destructive = false
    let perform: @MainActor () -> Void
}

extension QuickPanelController {
    func toggleAIPopup() {
        if aiPopup.isVisible {
            aiPopup.close()
        } else {
            palette.close()
            aiPopup.open()
            // The AI page always opens on a fresh chat; the previous one is listed under CHATS.
            fileCurrentChat()
            model?.assistantKey.refresh()
            model?.syncAssistantVaultAgents()
        }
        objectWillChange.send()
    }

    var aiActions: [QuickPanelAIAction] {
        let assistant = model?.assistant
        var actions: [QuickPanelAIAction] = [
            .init(id: "new", title: "New Chat", symbol: "plus.bubble", keys: "⌘N") { [weak self] in self?.newAIChat() },
            .init(
                id: "previous", title: "Go to Previous Chat", symbol: "arrow.left.circle", keys: "⌘["
            ) { [weak self] in
                self?.stepAIChat(older: true)
            },
            .init(id: "next", title: "Go to Next Chat", symbol: "arrow.right.circle", keys: "⌘]") { [weak self] in
                self?.stepAIChat(older: false)
            },
            .init(id: "model", title: "Change Model…", symbol: "cpu", keys: "⇧⌘M") { [weak self] in
                self?.showModelPicker()
            },
            .init(id: "copy", title: "Copy Last Answer", symbol: "doc.on.doc", keys: "⇧⌘C") { [weak self] in
                self?.copyLastAnswer()
            },
        ]
        if assistant?.isStreaming == true {
            actions.append(
                .init(id: "stop", title: "Stop Answer", symbol: "stop.circle", keys: "⌘.") { assistant?.stop() })
        }
        actions += [
            .init(id: "zoomIn", title: "Zoom In", symbol: "plus.magnifyingglass", keys: "⌘+") { [weak self] in
                self?.zoom(by: 1)
            },
            .init(id: "zoomOut", title: "Zoom Out", symbol: "minus.magnifyingglass", keys: "⌘-") { [weak self] in
                self?.zoom(by: -1)
            },
            .init(id: "actual", title: "Actual Size", symbol: "1.magnifyingglass", keys: "⌘0") { [weak self] in
                self?.resetZoom()
            },
            .init(id: "workspace", title: "Open in Daily Workspace", symbol: "macwindow") { [weak self] in
                self?.open(.assistant)
            },
            .init(id: "clear", title: "Delete Chat", symbol: "trash", keys: "⌃X", destructive: true) { [weak self] in
                self?.newAIChat()
            },
        ]
        // ⌘K is still the way to the other panel views from the AI page.
        actions += QuickPanelRoute.allCases.map { route in
            QuickPanelAIAction(
                id: "route:\(route.rawValue)", title: "Go to \(route.title)", symbol: route.symbol
            ) { [weak self] in
                self?.toggleAIPopup()
                self?.navigate(to: route)
            }
        }
        return actions
    }

    /// `/` commands typed in the chat field.
    var aiSlashActions: [QuickPanelAIAction] {
        guard let draft = model?.navigation.assistantDraft, draft.hasPrefix("/"), !draft.contains(" ") else {
            return []
        }
        let typed = draft.dropFirst().lowercased()
        let commands: [(String, String)] = [
            ("new", "new"), ("model", "model"), ("copy", "copy"), ("stop", "stop"), ("zoom-in", "zoomIn"),
            ("zoom-out", "zoomOut"), ("reset-zoom", "actual"), ("open", "workspace"),
        ]
        let byID = Dictionary(uniqueKeysWithValues: aiActions.map { ($0.id, $0) })
        let panelCommands = commands.compactMap { name, id -> QuickPanelAIAction? in
            guard typed.isEmpty || name.hasPrefix(typed), let action = byID[id] else { return nil }
            return QuickPanelAIAction(
                id: "slash:\(name)", title: "/\(name)  \(action.title)", symbol: action.symbol, keys: action.keys
            ) { [weak self] in
                self?.model?.navigation.assistantDraft = ""
                action.perform()
            }
        }
        return panelCommands + AssistantCommand.matching(String(typed)).map(vaultCommandAction)
    }

    /// A vault command: one that takes text puts `/name ` in the field to type after; one that doesn't runs now.
    private func vaultCommandAction(_ command: AssistantCommand) -> QuickPanelAIAction {
        QuickPanelAIAction(
            id: "vault:\(command.name)", title: "\(command.usage)  \(command.title)", symbol: command.symbol
        ) { [weak self] in
            guard let self, let model = self.model else { return }
            if command.argument == nil {
                model.navigation.assistantDraft = "/\(command.name)"
                self.aiPopup.notice = nil
                self.sendAssistantDraft()
            } else {
                model.navigation.assistantDraft = "/\(command.name) "
            }
        }
    }

    var aiModelOptions: [QuickPanelModelOption] {
        let words = aiPopup.listQuery.lowercased().split(separator: " ")
        return aiPopup.models.filter { option in
            words.allSatisfy { "\(option.id) \(option.name)".lowercased().contains($0) }
        }
    }

    var aiFilteredActions: [QuickPanelAIAction] {
        let words = aiPopup.listQuery.lowercased().split(separator: " ")
        return aiActions.filter { action in words.allSatisfy { action.title.lowercased().contains($0) } }
    }

    func newAIChat() {
        guard fileCurrentChat() else { return }
        model?.navigation.assistantDraft = ""
        aiPopup.layer = .chat
        aiPopup.notice = nil
    }

    func copyLastAnswer() {
        guard let answer = model?.assistant.turns.last?.answer, !answer.isEmpty else {
            aiPopup.notice = "No answer to copy yet"
            return
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(answer, forType: .string)
        aiPopup.notice = "Copied the last answer"
    }

    /// ⇧⌘M: list the provider's models with the user's key. Nothing is requested while the Assistant is off.
    func showModelPicker() {
        aiPopup.show(.models)
        guard aiPopup.layer == .models, let model else { return }
        let provider = model.preferences.assistantProvider
        guard aiPopup.needsModels(for: provider) else { return }
        guard model.preferences.assistantEnabled else {
            aiPopup.setModelsStatus("Turn on the Assistant in Settings → AI to list models")
            return
        }
        // The key always comes from the provider being listed, is read off the main actor, and a missing key
        // is reported here rather than as an Assistant error.
        let store = provider == .anthropic ? model.assistant.keyStore : model.assistant.openRouterKeyStore
        aiPopup.setModelsStatus("Loading \(provider.title) models…")
        Task {
            let key = await Task.detached(priority: .userInitiated) {
                (try? store.read())?.trimmingCharacters(in: .whitespacesAndNewlines)
            }.value
            guard aiPopup.layer == .models, model.preferences.assistantProvider == provider else { return }
            guard let key, !key.isEmpty else {
                aiPopup.setModelsStatus("Add your \(provider.title) API key in Settings → AI")
                return
            }
            do {
                let options = try await QuickPanelModelCatalog.fetch(provider: provider, key: key)
                aiPopup.setModels(options, provider: provider)
            } catch {
                aiPopup.setModelsStatus("Could not list \(provider.title) models")
            }
        }
    }

    /// Changing the model starts a new conversation (the Assistant never mixes models in one transcript).
    func selectModel(_ option: QuickPanelModelOption) {
        guard let model else { return }
        if model.preferences.assistantProvider == .anthropic {
            model.preferences.assistantModel = option.id
        } else {
            model.preferences.openRouterModel = option.id
        }
        model.assistant.setModel(option.id)
        aiPopup.layer = .chat
        aiPopup.notice = "Switched to \(option.name) · new chat"
    }

    func sendAIDraft() {
        if let first = aiSlashActions.first {
            first.perform()
            return
        }
        aiPopup.notice = nil
        sendAssistantDraft()
    }

    /// The popup is modal: chat keys go to its text field, list layers own typing like the ⌘K popup.
    func handleAIPopupKey(keyCode: UInt16, characters: String, modifiers: NSEvent.ModifierFlags) -> Bool {
        let command = modifiers.contains(.command)
        let shift = modifiers.contains(.shift)
        let key = characters.lowercased()
        if command, let handled = handleAIPopupCommand(key, shift: shift) { return handled }
        if keyCode == 53 {
            if aiPopup.layer != .chat {
                aiPopup.layer = .chat
            } else {
                toggleAIPopup()
            }
            return true
        }
        if aiPopup.layer != .chat {
            return handleAIListKey(keyCode: keyCode, characters: characters, modifiers: modifiers)
        }
        return handleAIChatKey(keyCode: keyCode, characters: characters, modifiers: modifiers)
    }

    private func handleAIChatKey(keyCode: UInt16, characters: String, modifiers: NSEvent.ModifierFlags) -> Bool {
        let key = characters.lowercased()
        if modifiers.contains(.control), let next = Self.sectionMoves[key] {
            aiPopup.section = next(aiPopup.section)
            return true
        }
        if aiPopup.section != .ask {
            return handleAIReadingKey(keyCode: keyCode, key: characters, modifiers: modifiers)
        }
        let slash = aiSlashActions
        if !slash.isEmpty, [125, 126].contains(keyCode) {
            moveAIList(by: keyCode == 125 ? 1 : -1, count: slash.count)
            return true
        }
        if [36, 76].contains(keyCode), !modifiers.contains(.shift) {
            if slash.indices.contains(aiPopup.listIndex) {
                let action = slash[aiPopup.listIndex]
                aiPopup.listIndex = 0
                action.perform()
            } else {
                sendAIDraft()
            }
            return true
        }
        if modifiers.contains(.control) && key == "x" {
            newAIChat()
            return true
        }
        return false
    }

    private func handleAIPopupCommand(_ key: String, shift: Bool) -> Bool? {
        let commands: [String: (QuickPanelController) -> Void] = [
            "⇧m": { $0.showModelPicker() }, "k": { $0.aiPopup.show(.actions) }, "j": { $0.toggleAIPopup() },
            "[": { $0.stepAIChat(older: true) }, "]": { $0.stepAIChat(older: false) }, "n": { $0.newAIChat() },
            "⇧c": { $0.copyLastAnswer() }, "=": { $0.zoom(by: 1) }, "+": { $0.zoom(by: 1) },
            "⇧+": { $0.zoom(by: 1) }, "-": { $0.zoom(by: -1) }, "0": { $0.resetZoom() },
            ".": { $0.model?.assistant.stop() },
        ]
        guard let command = commands[(shift ? "⇧" : "") + key] else { return nil }
        command(self)
        return true
    }

    /// ⌃h left to QUESTIONS, ⌃l right to the chat, ⌃k up to the chat, ⌃j down to ASK.
    private static let sectionMoves: [String: (QuickPanelAIPopup.Section) -> QuickPanelAIPopup.Section] = [
        "h": { _ in .chats },
        "l": { $0 == .chats ? .conversation : $0 },
        "k": { $0 == .ask ? .conversation : $0 },
        "j": { _ in .ask },
    ]

    /// CHATS and AI CHAT: in AI CHAT j/k step through questions, g/G jump to the ends, Return reads the selected
    /// answer, and any other letter starts typing in ASK.
    private func handleAIReadingKey(keyCode: UInt16, key: String, modifiers: NSEvent.ModifierFlags) -> Bool {
        if aiPopup.section == .chats, let handled = handleAIChatsKey(keyCode: keyCode, key: key) { return handled }
        let count = model?.assistant.turns.count ?? 0
        switch key {
        case "j": focusAITurn(by: 1)
        case "k": focusAITurn(by: -1)
        case "g": if count > 0 { aiPopup.focusedTurn = 0 }
        case "G": if count > 0 { aiPopup.focusedTurn = count - 1 }
        default:
            if [36, 76].contains(keyCode) {
                aiPopup.section = .conversation
            } else if !modifiers.contains(.command), !modifiers.contains(.control), !key.isEmpty,
                key.unicodeScalars.allSatisfy({ $0.value >= 32 && $0.value < 0xF700 })
            {
                aiPopup.section = .ask
                model?.navigation.assistantDraft += key
            } else {
                return false
            }
        }
        return true
    }

    func focusAITurn(by offset: Int) {
        let count = model?.assistant.turns.count ?? 0
        guard count > 0 else { return }
        let current = aiPopup.focusedTurn ?? count
        aiPopup.focusedTurn = min(count - 1, max(0, current + offset))
    }

    private func runSelectedAIListRow() {
        let index = aiPopup.listIndex
        if aiPopup.layer == .models {
            let options = aiModelOptions
            if options.indices.contains(index) { selectModel(options[index]) }
        } else {
            let actions = aiFilteredActions
            guard actions.indices.contains(index) else { return }
            aiPopup.layer = .chat
            actions[index].perform()
        }
    }

    private func handleAIListKey(keyCode: UInt16, characters: String, modifiers: NSEvent.ModifierFlags) -> Bool {
        let count = aiPopup.layer == .models ? aiModelOptions.count : aiFilteredActions.count
        switch keyCode {
        case 125, 48: moveAIList(by: 1, count: count)
        case 126: moveAIList(by: -1, count: count)
        case 36, 76: runSelectedAIListRow()
        case 51, 117:
            if !aiPopup.listQuery.isEmpty { aiPopup.listQuery.removeLast() }
        default:
            if modifiers.contains(.command) || modifiers.contains(.control) { return false }
            if characters.unicodeScalars.allSatisfy({ $0.value >= 32 && $0.value < 0xF700 }) {
                aiPopup.listQuery += characters
            }
        }
        return true
    }

    private func moveAIList(by offset: Int, count: Int) {
        guard count > 0 else { return }
        aiPopup.listIndex = (aiPopup.listIndex + offset + count) % count
    }
}
