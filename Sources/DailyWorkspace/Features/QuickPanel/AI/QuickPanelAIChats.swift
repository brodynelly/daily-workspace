import DailyCore
import Foundation
import SwiftUI

extension AssistantConversation {
    /// A total order also keeps historical forks and equal-clock chats reachable.
    static func startsBefore(_ lhs: AssistantConversation, _ rhs: AssistantConversation) -> Bool {
        if lhs.startedAt != rhs.startedAt { return lhs.startedAt < rhs.startedAt }
        return lhs.id.uuidString < rhs.id.uuidString
    }
}

/// Earlier AI chats: this run's, plus saved ones when chat history is on (Settings → AI → Agent). They are
/// opened explicitly from CHATS, ⌘[ / ⌘] or Return; opening the AI page always starts a fresh chat.
extension QuickPanelAIPopup {
    func file(_ conversation: AssistantConversation) {
        chats.removeAll { $0.id == conversation.id }
        chats.append(conversation)
        chats.sort { AssistantConversation.startsBefore($1, $0) }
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
        let filedAt = Dictionary(uniqueKeysWithValues: aiPopup.chats.map { ($0.id, $0.archivedAt) })
        for chat in model.conversationArchive.conversations where chat.id != model.assistant.conversationID {
            // A failed archive save leaves the old disk version available. Keep any newer in-memory copy.
            if let newer = filedAt[chat.id], newer >= chat.archivedAt { continue }
            aiPopup.file(chat)
        }
    }

    /// Files the current conversation (if any and not mid-answer) and clears it. Returns false while answering.
    @discardableResult
    func fileCurrentChat() -> Bool {
        guard let model, !model.assistant.isStreaming else { return false }
        let assistant = model.assistant
        let current = assistant.archivedConversation()
        if let current { aiPopup.file(current) }
        // Routines save while the panel is closed, so pick up what the archive gained since.
        fileSavedChats(from: model)
        if current != nil {
            assistant.leaveConversation()
        } else {
            assistant.clear()
        }
        return true
    }

    /// Row 0 of CHATS is the current chat; rows 1… are earlier chats, newest first.
    var aiChatRowCount: Int { aiPopup.chats.count + 1 }

    func openAIChatRow(_ row: Int) {
        if row > 0, model?.assistant.isStreaming == true {
            aiPopup.notice = "Finish or stop the current answer first"
            return
        }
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
        // Keep the original even without disk history once a follow-up gives the session a new identity. While it
        // is still open it stays out of the list, so it can't be removed from there and then filed back.
        assistant.onContinueElsewhere = { [weak self] original in self?.aiPopup.file(original) }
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
        guard let assistant = model?.assistant, !assistant.isStreaming else { return }
        let current = assistant.archivedConversation()
        let candidates = aiPopup.chats.filter { chat in
            guard chat.id != assistant.conversationID else { return false }
            guard let current else { return older }
            return older
                ? AssistantConversation.startsBefore(chat, current)
                : AssistantConversation.startsBefore(current, chat)
        }
        let next =
            older
            ? candidates.max(by: AssistantConversation.startsBefore)
            : candidates.min(by: AssistantConversation.startsBefore)
        if let next {
            openAIChat(next.id)
        } else if !older, current != nil {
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
                    model?.assistant.luunaEngine?.discard(id)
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

/// The Chats pane: the open chat, then earlier chats newest first, then where chats are kept.
@MainActor
struct QuickPanelAIChatsView: View {
    @ObservedObject var controller: QuickPanelController
    @ObservedObject var popup: QuickPanelAIPopup
    @ObservedObject var assistant: AssistantSession
    @ObservedObject var preferences: Preferences
    private typealias Ink = QuickPanelPascalSkin.Ink

    private var focused: Bool { popup.layer == .chat && popup.section == .chats }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            QuickPanelAIPaneLabel(title: "Chats", active: focused)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        row(
                            0, title: assistant.turns.first?.question ?? assistant.pendingQuestion ?? "New chat",
                            detail: assistant.turns.isEmpty ? "Current" : "Current · \(answers(assistant.turns.count))",
                            current: true)
                        if !popup.chats.isEmpty {
                            QuickPanelAIPaneLabel(title: "Earlier", context: "\(popup.chats.count)", active: false)
                                .padding(.horizontal, PascalMetrics.rowPadding)
                                .padding(.top, 12)
                                .padding(.bottom, 4)
                        }
                        ForEach(Array(popup.chats.enumerated()), id: \.element.id) { index, chat in
                            row(
                                index + 1, title: chat.title,
                                detail: "\(answers(chat.turns.count)) · \(Self.age(chat.archivedAt))"
                                    + (chat.model == preferences.selectedAssistantModel ? "" : " · \(chat.model)"),
                                current: false)
                        }
                    }
                }
                .onChange(of: popup.chatIndex) { _, index in proxy.scrollTo(index) }
            }

            QuickPanelHairline()

            Text(preferences.agent.saveConversations ? "Chats are saved on this Mac" : "Chats stay until the app quits")
                .panelText(.caption)
                .foregroundStyle(Ink.tertiary)
                .lineLimit(1)
                .help("Settings → AI → Agent")
        }
    }

    /// The keyboard row is fully highlighted while Chats has the keyboard; otherwise the open chat keeps a dim one.
    private func row(_ index: Int, title: String, detail: String, current: Bool) -> some View {
        let cursor = popup.section == .chats && popup.chatIndex == index
        let highlighted = cursor || (current && popup.section != .chats)
        let open = {
            popup.section = .chats
            popup.chatIndex = index
            controller.openAIChatRow(index)
        }
        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                if current && assistant.isStreaming {
                    QuickPanelStatusDot(status: "running")
                }
                Text(title)
                    .panelText(.body, weight: current ? .medium : nil)
                    .foregroundStyle(highlighted ? Ink.title : Ink.primary)
            }
            Text(detail)
                .panelText(.callout)
                .foregroundStyle(Ink.secondary)
        }
        .lineLimit(1)
        .padding(.horizontal, PascalMetrics.rowPadding)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .pascalSelection(highlighted, focused: cursor)
        .contentShape(Rectangle())
        .id(index)
        .onTapGesture(perform: open)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title), \(detail)")
        .accessibilityAddTraits(cursor ? [.isSelected, .isButton] : .isButton)
        .accessibilityAction { open() }
    }

    private func answers(_ count: Int) -> String { "\(count) \(count == 1 ? "answer" : "answers")" }

    static func age(_ date: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        formatter.dateTimeStyle = .named
        let now = Date()
        return now.timeIntervalSince(date) < 60
            ? "just now" : formatter.localizedString(for: min(date, now), relativeTo: now)
    }
}

/// A pane's quiet sentence-case label (11 pt semibold), brighter while the pane has the keyboard, with an optional
/// tertiary count or context. Matches `PascalPane`'s own header.
struct QuickPanelAIPaneLabel: View {
    let title: String
    var context = ""
    let active: Bool
    private typealias Ink = QuickPanelPascalSkin.Ink

    var body: some View {
        HStack(spacing: 6) {
            Text(title)
                .panelText(.section)
                .foregroundStyle(active ? Ink.footer : Ink.secondary)
            if !context.isEmpty {
                Text(context)
                    .panelText(.section, weight: .regular)
                    .foregroundStyle(Ink.tertiary)
            }
        }
        .lineLimit(1)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// A centred empty or unavailable state: a light symbol, a title and one line of detail, then any actions.
struct QuickPanelAIEmptyState<Actions: View>: View {
    let symbol: String
    let title: String
    let detail: String
    @ViewBuilder var actions: Actions
    private typealias Ink = QuickPanelPascalSkin.Ink

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: symbol)
                .panelIcon(.hero)
                .foregroundStyle(Ink.tertiary)
                .padding(.bottom, 4)
                .accessibilityHidden(true)
            Text(title)
                .panelText(.title)
                .foregroundStyle(Ink.title)
            Text(detail)
                .panelText(.subtitle)
                .foregroundStyle(Ink.secondary)
                .multilineTextAlignment(.center)
                .lineSpacing(2)
                .frame(maxWidth: 340)
                .fixedSize(horizontal: false, vertical: true)
            actions
                .padding(.top, 8)
        }
        .padding(PascalMetrics.edgeInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
    }
}

extension QuickPanelAIEmptyState where Actions == EmptyView {
    init(symbol: String, title: String, detail: String) {
        self.init(symbol: symbol, title: title, detail: detail) { EmptyView() }
    }
}

/// A small rounded text button on the `activePill` ground (24 pt, control radius).
struct QuickPanelAIControlButton: View {
    let title: String
    let action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false
    private typealias Ink = QuickPanelPascalSkin.Ink

    var body: some View {
        Button(action: action) {
            Text(title)
                .panelText(.callout, weight: .medium)
                .foregroundStyle(Ink.title)
                .padding(.horizontal, 10)
                .frame(height: PascalMetrics.controlSize)
                .background(
                    RoundedRectangle(cornerRadius: PascalMetrics.controlCornerRadius, style: .continuous)
                        .fill(hovered ? Ink.selection : Ink.activePill)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .animation(reduceMotion ? nil : PascalMetrics.motion, value: hovered)
    }
}
