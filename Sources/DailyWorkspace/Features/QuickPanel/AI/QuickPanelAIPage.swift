import DailyCore
import SwiftUI

/// ⌘J / `?`: the AI chat takes over the frosted panel content area. Chats lists the open chat and earlier ones
/// (⌘[ / ⌘] step between them), Chat shows the questions and answers, Ask is the composer.
extension QuickPanelPascalSkin {
    @ViewBuilder func aiPage(width: CGFloat, height: CGFloat) -> some View {
        if let model = controller.model {
            QuickPanelAIPageView(controller: controller, popup: controller.aiPopup, model: model, width: width)
        } else {
            pane("Assistant", active: true) {
                QuickPanelAIEmptyState(
                    symbol: "sparkles", title: "The Assistant is unavailable",
                    detail: "The panel is not connected to Daily Workspace yet.")
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// The three panes. It observes the popup itself so the pane with the keyboard (⌃h ⌃j ⌃k ⌃l) is outlined at once.
@MainActor
struct QuickPanelAIPageView: View {
    @ObservedObject var controller: QuickPanelController
    @ObservedObject var popup: QuickPanelAIPopup
    let model: AppModel
    let width: CGFloat

    private func active(_ section: QuickPanelAIPopup.Section) -> Bool {
        popup.layer == .chat && popup.section == section
    }

    var body: some View {
        HStack(alignment: .top, spacing: PascalMetrics.cardSpacing) {
            PascalPane("Chats", active: active(.chats)) {
                QuickPanelAIChatsView(
                    controller: controller, popup: popup, assistant: model.assistant, preferences: model.preferences)
            }
            .frame(width: round(min(240, max(190, width * 0.26))))

            VStack(spacing: PascalMetrics.cardSpacing) {
                PascalPane("Chat", active: active(.conversation)) {
                    QuickPanelAIConversationView(
                        controller: controller, popup: popup, assistant: model.assistant,
                        key: model.assistantKey, navigation: model.navigation, preferences: model.preferences)
                }
                PascalPane("Ask", active: active(.ask)) {
                    QuickPanelAIComposerView(
                        controller: controller, popup: popup, assistant: model.assistant,
                        key: model.assistantKey, navigation: model.navigation, preferences: model.preferences)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The conversation: each question in a quiet bubble, then the answer as rendered Markdown.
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

    private var isConnected: Bool { preferences.assistantEnabled && key.canAsk }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            QuickPanelAIPaneLabel(title: "Chat", active: popup.layer == .chat && popup.section == .conversation)
            Group {
                if !isConnected {
                    disconnected
                } else if assistant.turns.isEmpty && !assistant.isStreaming && assistant.error == nil {
                    QuickPanelAIEmptyState(
                        symbol: "sparkles", title: "Ask the Assistant",
                        detail: "Ask about your projects, notes, calendar, or agents. Type / for commands.")
                } else {
                    transcript
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .overlay {
                GeometryReader { geometry in
                    QuickPanelAIMenus(
                        controller: controller, popup: popup, navigation: navigation, assistant: assistant,
                        preferences: preferences, maxHeight: geometry.size.height
                    )
                    .frame(
                        maxWidth: .infinity, maxHeight: .infinity,
                        alignment: popup.layer == .chat ? .bottomLeading : .bottomTrailing)
                }
            }
        }
        .animation(reduceMotion ? nil : PascalMetrics.motion, value: popup.layer)
    }

    private var transcript: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 24) {
                    ForEach(Array(assistant.turns.enumerated()), id: \.element.id) { index, turn in
                        exchange(
                            turn.question, answer: turn.answer, sources: turn.citations.count,
                            focused: popup.section == .conversation && popup.focusedTurn == index
                        ) {
                            if popup.layer == .chat { popup.section = .conversation }
                        }
                        .id(index)
                    }
                    if assistant.isStreaming {
                        exchange(
                            assistant.pendingQuestion ?? "", answer: assistant.liveText, sources: 0,
                            pending: assistant.liveText.isEmpty)
                    }
                    if let error = assistant.error {
                        errorNote(error)
                    }
                    Color.clear.frame(height: 1).id("end")
                }
                .padding(.vertical, 2)
                .padding(.trailing, 8)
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

    /// One question and its answer. The question is the user's own turn: a quiet `pane` bubble, outlined while
    /// j / k have it selected.
    private func exchange(
        _ question: String, answer: String, sources: Int, pending: Bool = false, focused: Bool = false,
        onTapQuestion: (() -> Void)? = nil
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(question)
                .panelText(.body)
                .foregroundStyle(Ink.title)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: PascalMetrics.cardCornerRadius, style: .continuous)
                        .fill(Ink.header)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: PascalMetrics.cardCornerRadius, style: .continuous)
                        .strokeBorder(focused ? Ink.activeRule : Ink.subtleRule, lineWidth: 0.5)
                )
                .contentShape(RoundedRectangle(cornerRadius: PascalMetrics.cardCornerRadius, style: .continuous))
                .onTapGesture { onTapQuestion?() }
                .accessibilityLabel("You asked: \(question)")
            if pending {
                HStack(spacing: 8) {
                    QuickPanelStatusDot(status: "running")
                    Text("Thinking…")
                        .panelText(.body)
                        .foregroundStyle(Ink.secondary)
                }
            } else {
                QuickPanelMarkdownView(text: answer)
            }
            if sources > 0 {
                HStack(spacing: 6) {
                    Image(systemName: "link")
                        .panelIcon(.small)
                    Text("\(sources) \(sources == 1 ? "source" : "sources") cited · open in Daily Workspace to inspect")
                        .panelText(.caption)
                }
                .foregroundStyle(Ink.secondary)
                .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func errorNote(_ error: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .panelIcon(.small)
            Text(error)
                .panelText(.subtitle)
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(Ink.coral)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: PascalMetrics.controlCornerRadius, style: .continuous)
                .fill(Ink.coralSoft)
        )
    }

    /// The credential the selected engine needs: the app's API key, or Luuna's agent token with the Luuna engine.
    private var credential: String { key.engine == .luuna ? "Luuna agent token" : "API key" }

    /// Off and no-key stay two distinct states, each with the way to fix it.
    private var disconnected: some View {
        QuickPanelAIEmptyState(
            symbol: preferences.assistantEnabled ? "key" : "sparkles",
            title: preferences.assistantEnabled ? "No \(credential)" : "The Assistant is off",
            detail: preferences.assistantEnabled
                ? "Add the \(credential) in Settings → AI to chat here."
                : "Nothing is sent until you turn it on in Settings → AI."
        ) {
            QuickPanelAIControlButton(title: "Open Settings → AI") {
                navigation.showSettings(tab: .ai)
                controller.toggleAIPopup()
                controller.open(navigation.section)
            }
        }
    }
}

/// The Ask pane: the shared draft in the panel's search size. Return asks; `/` shows commands. Nothing is sent
/// while the Assistant is off or has no key, and the placeholder says which.
@MainActor
struct QuickPanelAIComposerView: View {
    @ObservedObject var controller: QuickPanelController
    @ObservedObject var popup: QuickPanelAIPopup
    @ObservedObject var assistant: AssistantSession
    @ObservedObject var key: AssistantKey
    @ObservedObject var navigation: AppNavigation
    @ObservedObject var preferences: Preferences
    @FocusState private var fieldFocused: Bool
    @State private var modelHovered = false
    private typealias Ink = QuickPanelPascalSkin.Ink

    private var isConnected: Bool { preferences.assistantEnabled && key.canAsk }

    private var placeholder: String {
        if !preferences.assistantEnabled { return "The Assistant is off" }
        if !key.canAsk {
            return key.engine == .luuna
                ? "No Luuna agent token · add one in Settings → AI" : "No API key · add one in Settings → AI"
        }
        return "Ask anything, or / for commands…"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                QuickPanelAIPaneLabel(title: "Ask", active: popup.layer == .chat && popup.section == .ask)
                Spacer(minLength: 8)
                modelChip
            }
            // On its own line so its key clause (e.g. "follow-ups start fresh context") is never cut off.
            if let notice = popup.notice {
                Text(notice)
                    .panelText(.caption)
                    .foregroundStyle(Ink.cyan)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 10) {
                Image(systemName: "sparkles")
                    .panelIcon(.leading)
                    .foregroundStyle(isConnected ? Ink.cyan : Ink.tertiary)
                    .accessibilityHidden(true)
                ZStack(alignment: .leading) {
                    if navigation.assistantDraft.isEmpty {
                        Text(placeholder)
                            .panelText(.search)
                            .foregroundStyle(Ink.tertiary)
                            .lineLimit(1)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                    TextField("", text: $navigation.assistantDraft)
                        .textFieldStyle(.plain)
                        .panelText(.search)
                        .foregroundStyle(Ink.primary)
                        .focused($fieldFocused)
                        .disabled(!isConnected)
                        .accessibilityLabel("Ask AI")
                        .accessibilityHint(placeholder)
                }
                if assistant.isStreaming { ProgressView().controlSize(.small) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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

    /// The provider and model; a click opens the model list (⇧⌘M).
    private var modelChip: some View {
        Button {
            controller.showModelPicker()
        } label: {
            HStack(spacing: 6) {
                Text(preferences.assistantProvider.title)
                    .foregroundStyle(Ink.tertiary)
                Text(preferences.selectedAssistantModel)
                    .foregroundStyle(Ink.primary)
                    .truncationMode(.middle)
                Image(systemName: "chevron.up.chevron.down")
                    .panelIcon(.micro)
                    .foregroundStyle(Ink.tertiary)
            }
            .panelText(.callout)
            .lineLimit(1)
            .padding(.horizontal, 8)
            .frame(height: PascalMetrics.controlSize)
            .background(
                RoundedRectangle(cornerRadius: PascalMetrics.controlCornerRadius, style: .continuous)
                    .fill(modelHovered ? Ink.activePill : Ink.hover)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { modelHovered = $0 }
        .help("Change model (⇧⌘M)")
        .accessibilityLabel("Model: \(preferences.selectedAssistantModel). Change model")
    }

    private func focus() {
        let wanted = popup.layer == .chat && popup.section == .ask
        DispatchQueue.main.async { fieldFocused = wanted }
    }
}
