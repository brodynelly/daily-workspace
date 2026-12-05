import Foundation

/// Earlier AI chats: this run's, plus saved ones when chat history is on (Settings → AI → Agent). They are
/// opened explicitly from CHATS, ⌘[ / ⌘] or Return; opening the AI page always starts a fresh chat.
extension QuickPanelAIPopup {
    func file(_ conversation: AssistantConversation) {
        chats.removeAll { $0.id == conversation.id }
        chats.append(conversation)
        chats.sort { $0.startedAt > $1.startedAt }
    }

    func take(_ id: AssistantConversation.ID) -> AssistantConversation? {
        guard let index = chats.firstIndex(where: { $0.id == id }) else { return nil }
        return chats.remove(at: index)
    }

    func discard(_ id: AssistantConversation.ID) { chats.removeAll { $0.id == id } }
}

extension QuickPanelController {
    /// Saved chats join CHATS; the open conversation stays out of the list.
    func fileSavedChats(from model: AppModel) {
        // Delete all history also removes the copies this panel holds.
        aiPopup.chats.removeAll { model.conversationArchive.wasDeleted($0) }
        for chat in model.conversationArchive.conversations where chat.id != model.assistant.conversationID {
            aiPopup.file(chat)
        }
    }

    /// Files the current conversation (if any and not mid-answer) and clears it. Returns false while answering.
    @discardableResult
    func fileCurrentChat() -> Bool {
        guard let model, !model.assistant.isStreaming else { return false }
        let assistant = model.assistant
        if let current = assistant.archivedConversation() { aiPopup.file(current) }
        // Routines save while the panel is closed, so pick up what the archive gained since.
        fileSavedChats(from: model)
        assistant.clear()
        return true
    }

    /// Row 0 of CHATS is the current chat; rows 1… are earlier chats, newest first.
    var aiChatRowCount: Int { aiPopup.chats.count + 1 }

    func openAIChatRow(_ row: Int) {
        aiPopup.chatIndex = 0
        guard row > 0, aiPopup.chats.indices.contains(row - 1) else {
            aiPopup.section = .conversation
            return
        }
        openAIChat(aiPopup.chats[row - 1].id)
    }

    func openAIChat(_ id: AssistantConversation.ID) {
        guard let model, !model.assistant.isStreaming, let chosen = aiPopup.take(id) else { return }
        let assistant = model.assistant
        // Delete all history removed it, even if its file is still on disk; say so rather than drop it silently.
        guard !model.conversationArchive.wasDeleted(chosen) else {
            aiPopup.notice = model.conversationArchive.deleteAllError ?? "This chat was deleted with all chat history."
            return
        }
        if let current = assistant.archivedConversation() { aiPopup.file(current) }
        let resumed = assistant.restore(chosen)
        // A question the app quit or crashed on comes back as the draft, ready to ask again.
        model.navigation.assistantDraft = chosen.interruptedQuestion ?? ""
        aiPopup.focusedTurn = nil
        aiPopup.chatIndex = 0
        aiPopup.section = .conversation
        aiPopup.notice =
            resumed
            ? "Opened “\(chosen.title)”"
            : "Opened “\(chosen.title)” · the model or vault changed, so follow-ups start fresh context"
    }

    /// ⌘[ opens the next older chat, ⌘] the next newer one, ordered by when each chat started.
    func stepAIChat(older: Bool) {
        guard let assistant = model?.assistant else { return }
        let currentStart = assistant.turns.first?.askedAt
        let candidates = aiPopup.chats.filter { chat in
            guard let currentStart else { return older }
            return older ? chat.startedAt < currentStart : chat.startedAt > currentStart
        }
        let next =
            older ? candidates.max { $0.startedAt < $1.startedAt } : candidates.min { $0.startedAt < $1.startedAt }
        if let next {
            openAIChat(next.id)
        } else if !older, currentStart != nil {
            fileCurrentChat()
            aiPopup.notice = "New chat"
        }
    }

    /// CHATS: j/k select, g/G jump, Return opens, x removes an earlier chat from the list.
    func handleAIChatsKey(keyCode: UInt16, key: String) -> Bool? {
        let count = aiChatRowCount
        switch key {
        case "j": aiPopup.chatIndex = min(count - 1, aiPopup.chatIndex + 1)
        case "k": aiPopup.chatIndex = max(0, aiPopup.chatIndex - 1)
        case "g": aiPopup.chatIndex = 0
        case "G": aiPopup.chatIndex = count - 1
        case "x":
            let row = aiPopup.chatIndex
            if row > 0, aiPopup.chats.indices.contains(row - 1) {
                let id = aiPopup.chats[row - 1].id
                // A chat whose saved file is still on disk stays listed, with why, so x can be tried again.
                if let archive = model?.conversationArchive, !archive.delete(id) {
                    aiPopup.notice = archive.storageError ?? "This chat could not be deleted."
                } else {
                    aiPopup.discard(id)
                    aiPopup.notice = nil
                    aiPopup.chatIndex = min(row, aiChatRowCount - 1)
                }
            }
        default:
            guard [36, 76].contains(keyCode) else { return nil }
            openAIChatRow(aiPopup.chatIndex)
        }
        return true
    }
}
