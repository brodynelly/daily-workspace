import DailyCore
import SwiftUI

/// ⌘J / `?`: the AI chat takes over the frosted panel content area. Chats lists the current and
/// earlier chats (⌘[ / ⌘] step between them), Conversation shows answers, Ask is the composer.
extension QuickPanelPascalSkin {
    @ViewBuilder func aiPage(width: CGFloat, height: CGFloat) -> some View {
        if let model = controller.model {
            let left = round(min(280, max(200, width * 0.27)))
            HStack(alignment: .top, spacing: 12) {
                pane(
                    "Chats",
                    active: controller.aiPopup.layer == .chat && controller.aiPopup.section == .chats,
                    showsHeader: true
                ) {
                    QuickPanelAIChatsView(
                        controller: controller, popup: controller.aiPopup, assistant: model.assistant,
                        preferences: model.preferences)
                }
                .frame(width: left)

                VStack(spacing: 12) {
                    pane(
                        "Conversation",
                        active: controller.aiPopup.layer == .chat && controller.aiPopup.section == .conversation
                    ) {
                        QuickPanelAIConversationView(
                            controller: controller, popup: controller.aiPopup, assistant: model.assistant,
                            key: model.assistantKey, navigation: model.navigation, preferences: model.preferences)
                    }
                    pane("Ask", active: controller.aiPopup.layer == .chat && controller.aiPopup.section == .ask) {
                        QuickPanelAIComposerView(
                            controller: controller, popup: controller.aiPopup, assistant: model.assistant,
                            key: model.assistantKey, navigation: model.navigation, preferences: model.preferences)
                    }
                    .frame(height: 76)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            pane("Assistant", active: true) {
                Text("The Assistant is unavailable.")
                    .panelFont(14)
                    .foregroundStyle(Ink.empty)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// The conversation: each question, then the answer as rendered Markdown.
@MainActor
struct QuickPanelAIConversationView: View {
    @ObservedObject var controller: QuickPanelController
    @ObservedObject var popup: QuickPanelAIPopup
    @ObservedObject var assistant: AssistantSession
    @ObservedObject var key: AssistantKey
    @ObservedObject var navigation: AppNavigation
    @ObservedObject var preferences: Preferences
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private typealias Ink = QuickPanelPascalSkin.Ink

    private var isConnected: Bool { preferences.assistantEnabled && key.isSaved }

    var body: some View {
        Group {
            if isConnected {
                transcript
            } else {
                disconnected
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .overlay(alignment: .bottomTrailing) { cornerList }
        .animation(reduceMotion ? nil : PascalMetrics.motion, value: popup.layer)
        .panelFont(13.5)
    }

    private var transcript: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    if assistant.turns.isEmpty && !assistant.isStreaming {
                        intro
                    }
                    ForEach(Array(assistant.turns.enumerated()), id: \.element.id) { index, turn in
                        exchange(turn.question, turn.answer, sources: turn.citations.count) {
                            if popup.layer == .chat { popup.section = .conversation }
                        }
                        .id(index)
                    }
                    if assistant.isStreaming {
                        exchange(
                            assistant.pendingQuestion ?? "",
                            assistant.liveText.isEmpty ? "Thinking…" : assistant.liveText, sources: 0)
                    }
                    if let error = assistant.error {
                        Text(error)
                            .panelFont(13)
                            .foregroundStyle(Ink.coral)
                    }
                    Color.clear.frame(height: 1).id("end")
                }
                .padding(.horizontal, 4)
                .padding(.vertical, 6)
            }
            .onChange(of: assistant.liveText) { _, _ in proxy.scrollTo("end", anchor: .bottom) }
            .onChange(of: assistant.turns.count) { _, _ in proxy.scrollTo("end", anchor: .bottom) }
            .onChange(of: popup.focusedTurn) { _, turn in
                if let turn {
                    withAnimation(reduceMotion ? nil : PascalMetrics.motion) {
                        proxy.scrollTo(turn, anchor: .top)
                    }
                }
            }
        }
    }

    private var intro: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Ask about your projects, notes, calendar, or agents.")
                .panelFont(14)
                .foregroundStyle(Ink.footer)
            ChipFlow(spacing: 12) {
                QuickPanelKeyCaps(keys: "/", label: "Commands")
                QuickPanelKeyCaps(keys: "⌘K", label: "Actions")
                QuickPanelKeyCaps(keys: "⇧⌘M", label: "Model")
                QuickPanelKeyCaps(keys: "⌘[ ⌘]", label: "Chats")
                QuickPanelKeyCaps(keys: "⌃h ⌃j ⌃k ⌃l", label: "Sections")
            }
            .panelFont(11)
        }
        .padding(.top, 4)
    }

    private func exchange(
        _ question: String, _ answer: String, sources: Int, onTapQuestion: (() -> Void)? = nil
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Circle()
                    .fill(Ink.cyan)
                    .frame(width: 6, height: 6)
                    .offset(y: -2)
                Text(question)
                    .panelFont(14, weight: .semibold)
                    .foregroundStyle(Ink.title)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .contentShape(Rectangle())
            .onTapGesture { onTapQuestion?() }
            VStack(alignment: .leading, spacing: 6) {
                QuickPanelMarkdownView(text: answer)
                if sources > 0 {
                    Text("\(sources) \(sources == 1 ? "source" : "sources") cited · open in Daily Workspace to inspect")
                        .panelFont(11.5)
                        .foregroundStyle(Ink.meta)
                }
            }
            .padding(.leading, 14)
            .overlay(alignment: .leading) {
                Rectangle().fill(Ink.idleRule).frame(width: 1)
            }
        }
    }

    private var disconnected: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(
                preferences.assistantEnabled
                    ? "Add an API key in Settings → AI to chat here."
                    : "The Assistant is off. Nothing is sent until you turn it on in Settings → AI."
            )
            .panelFont(13.5)
            .foregroundStyle(Ink.footer)
            Button {
                navigation.showSettings(tab: .ai)
                controller.toggleAIPopup()
                controller.open(navigation.section)
            } label: {
                Text("Open Settings → AI")
                    .panelFont(12.5, weight: .medium)
                    .foregroundStyle(Ink.title)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(Ink.activePill))
            }
            .buttonStyle(.plain)
        }
        .padding(4)
    }

    @ViewBuilder private var cornerList: some View {
        switch popup.layer {
        case .actions:
            QuickPanelAIList(
                title: "Actions",
                rows: controller.aiFilteredActions.map {
                    .init(id: $0.id, title: $0.title, symbol: $0.symbol, keys: $0.keys, destructive: $0.destructive)
                },
                selected: popup.listIndex, query: popup.listQuery, placeholder: "Search actions…", status: nil,
                onClose: { popup.layer = .chat },
                run: { index in
                    let actions = controller.aiFilteredActions
                    guard actions.indices.contains(index) else { return }
                    popup.layer = .chat
                    actions[index].perform()
                })
        case .models:
            QuickPanelAIList(
                title: "Models",
                rows: controller.aiModelOptions.map { option in
                    .init(
                        id: option.id, title: option.name,
                        symbol: option.id == preferences.selectedAssistantModel ? "checkmark" : "cpu",
                        detail: option.name == option.id ? "" : option.id)
                },
                selected: popup.listIndex, query: popup.listQuery, placeholder: "Search models…",
                status: popup.modelsStatus,
                onClose: { popup.layer = .chat },
                run: { index in
                    let options = controller.aiModelOptions
                    if options.indices.contains(index) { controller.selectModel(options[index]) }
                })
        case .chat:
            let slash = controller.aiSlashActions
            if !slash.isEmpty {
                QuickPanelAIList(
                    title: "Commands",
                    rows: slash.map { .init(id: $0.id, title: $0.title, symbol: $0.symbol, keys: $0.keys) },
                    selected: popup.listIndex, query: nil, placeholder: "", status: nil
                ) { index in
                    if slash.indices.contains(index) { slash[index].perform() }
                }
            }
        }
    }
}

/// The Ask pane: the shared draft. Return asks; `/` shows commands.
@MainActor
struct QuickPanelAIComposerView: View {
    @ObservedObject var controller: QuickPanelController
    @ObservedObject var popup: QuickPanelAIPopup
    @ObservedObject var assistant: AssistantSession
    @ObservedObject var key: AssistantKey
    @ObservedObject var navigation: AppNavigation
    @ObservedObject var preferences: Preferences
    @FocusState private var fieldFocused: Bool
    private typealias Ink = QuickPanelPascalSkin.Ink

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "sparkles")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Ink.cyan)
                TextField("Ask anything, or / for commands…", text: $navigation.assistantDraft)
                    .textFieldStyle(.plain)
                    .panelFont(14)
                    .foregroundStyle(Ink.primary)
                    .focused($fieldFocused)
                    .disabled(!(preferences.assistantEnabled && key.isSaved))
                    .accessibilityLabel("Ask AI")
                if assistant.isStreaming { ProgressView().controlSize(.small) }
            }
            HStack(spacing: 12) {
                if let notice = popup.notice {
                    Text(notice).foregroundStyle(Ink.cyan)
                } else {
                    Text("\(preferences.assistantProvider.title) · \(preferences.selectedAssistantModel)")
                        .foregroundStyle(Ink.meta)
                }
            }
            .panelFont(11.5)
            .lineLimit(1)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture {
            if popup.layer == .chat {
                popup.section = .ask
                focus()
            }
        }
        .onAppear { focus() }
        .onChange(of: popup.layer) { _, _ in focus() }
        .onChange(of: popup.section) { _, _ in focus() }
        .onChange(of: fieldFocused) { _, focused in
            if focused && popup.layer == .chat && popup.section != .ask {
                popup.section = .ask
            }
        }
        .onChange(of: navigation.assistantDraft) { _, _ in
            if popup.layer == .chat { popup.listIndex = 0 }
        }
    }

    private func focus() {
        let wanted = popup.layer == .chat && popup.section == .ask
        DispatchQueue.main.async { fieldFocused = wanted }
    }
}
