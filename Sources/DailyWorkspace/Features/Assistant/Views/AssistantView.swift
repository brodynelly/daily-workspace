import DailyCore
import SwiftUI

/// Assistant: a chat about notes, projects, open loops and the calendar, answered with cited lookups, and vault
/// changes applied or queued for review per Settings → AI → Agent (the toolbar's Changes opens the list).
/// The transcript sits in a centred reading column with the composer pinned under it; the conversation's
/// questions, what it read, agent runs and where you left off are in the window inspector (the toolbar's Details
/// toggle, `ScreenInspector.conversationDetails`). Nothing is sent while the Assistant is off or the selected
/// provider has no key; the composer shows the selected model and where questions are sent.
struct AssistantView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var assistant: AssistantSession
    @EnvironmentObject private var key: AssistantKey
    @EnvironmentObject private var preferences: Preferences
    @EnvironmentObject private var navigation: AppNavigation
    @State private var showingChanges = false

    var body: some View {
        // One container for both states, so appearing runs once and a connection change only swaps its content.
        ZStack(alignment: .top) {
            if isConnected {
                chat.screenToolbar { actions }
            } else {
                notConnected.screenToolbar()
            }
        }
        .screenTitle(
            AppSection.assistant.title, subtitle: Self.subtitle(questions: isConnected ? assistant.turns.count : 0)
        )
        .sheet(isPresented: $showingChanges) {
            AgentChangesView(changes: model.vaultChanges) { path in
                showingChanges = false
                model.openNote(path)
            }
        }
        .onAppear {
            key.refresh()
            model.syncAssistantVaultAgents()
        }
    }

    private var isConnected: Bool { preferences.assistantEnabled && key.canAsk }

    private var chat: some View {
        VStack(spacing: 0) {
            AssistantTranscript(reveal: $navigation.assistantReveal)
                .frame(maxHeight: .infinity)
            VStack(alignment: .leading, spacing: Space.s2) {
                if let error = assistant.error { AssistantErrorNote(message: error) }
                // The AI inspector never shows on this screen (`AppNavigation.askAIAvailable`), so this is the
                // one composer for the shared draft.
                AssistantComposer(text: $navigation.assistantDraft)
            }
            .frame(maxWidth: Metrics.readingWidth)
            .padding(.horizontal, Metrics.pagePadding.leading)
            .padding(.top, Space.s2)
            .padding(.bottom, Space.s4)
            .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var notConnected: some View {
        Page(width: .reading) {
            AssistantConnect()
            Hairline()
            AssistantNativeRuns()
        }
    }

    /// New conversation, Stop while an answer runs, the vault changes, and the conversation details.
    @ViewBuilder private var actions: some View {
        ChangesButton(changes: model.vaultChanges) { showingChanges = true }
        Button("New conversation", systemImage: "plus.bubble") {
            assistant.clear()
            navigation.assistantDraft = ""
        }
        .disabled(assistant.turns.isEmpty && !assistant.isStreaming && assistant.error == nil)
        .help("Start over with an empty conversation")
        if assistant.isStreaming {
            let stop = KeyboardShortcutCatalog.binding(for: "assistant.stop", preferences: preferences)
            Button("Stop", systemImage: "stop.circle") { assistant.stop() }
                .keyboardShortcut(stop?.menuShortcut)
                .help(
                    "Stop the answer"
                        + (stop.map { " (\(KeyboardShortcutCatalog.label(for: $0)))" } ?? "")
                        + ". The conversation so far is kept as it was.")
        }
        Toggle(isOn: navigation.inspectorToggle(.conversationDetails)) {
            Label("Details", systemImage: "sidebar.trailing")
        }
        .help("Show this conversation's questions, what it read, agent runs and where you left off")
    }

    /// The window subtitle: how many questions this conversation holds, or none while it is empty.
    static func subtitle(questions: Int) -> String? {
        switch questions {
        case 0: return nil
        case 1: return "1 question"
        default: return "\(questions) questions"
        }
    }
}

/// Opens the vault change list, showing how many changes wait for review.
private struct ChangesButton: View {
    @ObservedObject var changes: VaultChanges
    let action: () -> Void

    var body: some View {
        let waiting = changes.pending.count
        Button(waiting == 0 ? "Changes" : "Changes (\(waiting))", systemImage: "doc.badge.clock", action: action)
            .help("Review, apply, reject or undo the Assistant's vault changes")
    }
}

/// Shown while the Assistant is off or has no key (the Luuna agent token, with the Luuna engine): what is missing,
/// what would be sent, and the one control that fixes it.
struct AssistantConnect: View {
    @EnvironmentObject private var key: AssistantKey
    @EnvironmentObject private var preferences: Preferences
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s3) {
            EmptyState(title, description: disclosure, systemImage: "lock.shield") {
                Button("Open AI settings") { model.navigation.showSettings(tab: .ai) }
                    .buttonStyle(.primary)
            }
            if let readError = key.readError {
                ReasonNote(readError, tone: .danger, next: "Unlock the login keychain, then open this screen again.")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var disclosure: String {
        Self.disclosure(engine: key.engine, provider: preferences.assistantProvider)
    }

    /// What is sent, to whom, and what must happen first. With the Luuna engine the questions go through Luuna's
    /// agent host to the selected provider, on Luuna's own key for it (for OpenRouter, the one Settings → AI can
    /// hand to Luuna).
    static func disclosure(engine: AssistantEngine, provider: AssistantProvider) -> String {
        let route = provider == .openRouter ? "OpenRouter and its selected model provider" : "Anthropic"
        if engine == .luuna {
            return "Questions and the notes, tasks and events the Assistant reads are sent to Luuna's agent host on "
                + "this Mac, which sends them to \(route) with Luuna's own key. Nothing is sent until you turn it "
                + "on and save the Luuna agent token."
        }
        return "Questions and the notes, tasks and events the Assistant reads are sent to \(route). "
            + "Nothing is sent until you turn it on and save the selected provider's API key."
    }

    private var title: String {
        if !preferences.assistantEnabled { return "The Assistant is off" }
        if key.engine == .luuna { return "Add the Luuna agent token" }
        if key.isChecking { return "Checking the Keychain" }
        return key.readError == nil
            ? "Add a \(preferences.assistantProvider.title) API key" : "The API key could not be read"
    }
}

/// A failed or refused turn: the reason in the danger tone, then the next step.
struct AssistantErrorNote: View {
    let message: String
    @EnvironmentObject private var model: AppModel

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.s3) {
            ReasonNote(message, tone: .danger, next: Self.nextStep(for: message))
                .frame(maxWidth: .infinity, alignment: .leading)
            if message.contains("Settings → AI") {
                Button("Open AI settings") { model.navigation.showSettings(tab: .ai) }
                    .buttonStyle(.text)
            }
        }
    }

    /// The step after an error. Messages that already name where to go get none.
    static func nextStep(for message: String) -> String? {
        if message.contains("Settings → AI") { return nil }
        if message.contains("declined") { return "Rephrase the question, or ask about something else." }
        return "Ask again. The conversation so far is unchanged."
    }
}
