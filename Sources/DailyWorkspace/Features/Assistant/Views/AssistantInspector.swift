import DailyCore
import SwiftUI

/// The same conversation as the Assistant screen, kept beside the current page in the window's
/// inspector column, with the same turns and composer at the inspector's width.
/// Page focus is disclosed here and sent only when the user presses Ask.
struct AssistantInspector: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var navigation: AppNavigation
    @EnvironmentObject private var assistant: AssistantSession
    @EnvironmentObject private var key: AssistantKey
    @EnvironmentObject private var preferences: Preferences
    @State private var reveal: UUID?

    private var isConnected: Bool { preferences.assistantEnabled && key.canAsk }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(.horizontal, Space.s4)
                .padding(.top, Space.s3)
                .padding(.bottom, Space.s2)
            Hairline()
            if isConnected {
                AssistantTranscript(reveal: $reveal, compact: true)
                    .padding(.horizontal, Space.s4)
                    .frame(maxHeight: .infinity)
                VStack(alignment: .leading, spacing: Space.s2) {
                    if assistant.turns.isEmpty && !assistant.isStreaming && navigation.assistantDraft.isEmpty {
                        SuggestionChip(question: suggestedQuestion) {
                            navigation.assistantDraft = suggestedQuestion
                            navigation.assistantComposerFocus += 1
                        }
                        .help("Fill the question without sending it")
                    }
                    if let error = assistant.error { AssistantErrorNote(message: error) }
                    AssistantComposer(text: $navigation.assistantDraft, autoFocus: true)
                }
                .padding(.horizontal, Space.s3)
                .padding(.top, Space.s2)
                .padding(.bottom, Space.s3)
            } else {
                ScrollView {
                    AssistantConnect()
                        .padding(Space.s4)
                }
                .frame(maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.surface)
        .onAppear {
            key.refresh()
            model.syncAssistantVaultAgents()
        }
    }

    /// What the conversation is about (the page it is beside) and its two actions. No close button: the
    /// inspector is the window's, closed by the toolbar's Ask AI toggle or its shortcut.
    private var header: some View {
        VStack(alignment: .leading, spacing: Space.s1) {
            HStack(alignment: .firstTextBaseline, spacing: Space.s2) {
                Text("Ask AI")
                    .textRole(.bodyStrong, lineBox: false)
                    .foregroundStyle(Theme.ink)
                    .accessibilityAddTraits(.isHeader)
                Text("On \(navigation.section.title)\(detail)")
                    .textRole(.caption, lineBox: false)
                    .foregroundStyle(Theme.inkMuted)
                    .lineLimit(1)
                    .textSelection(.enabled)
                Spacer(minLength: 0)
                if isConnected { actions }
            }
            Text("The page focus is sent only when you ask.")
                .textRole(.caption, lineBox: false)
                .foregroundStyle(Theme.inkMuted)
                .fixedSize(horizontal: false, vertical: true)
                .help(
                    "The page focus is sent only when you Ask. Lookups verify sources before answering.")
        }
    }

    @ViewBuilder private var actions: some View {
        if assistant.isStreaming {
            Button("Stop", systemImage: "stop.circle") { assistant.stop() }
                .labelStyle(.iconOnly)
                .buttonStyle(.quiet)
                .tint(Theme.inkMuted)
                .keyboardShortcut(
                    KeyboardShortcutCatalog.binding(for: "assistant.stop", preferences: preferences)?.menuShortcut
                )
                .help("Stop the answer. The conversation so far is kept as it was.")
                .accessibilityLabel("Stop")
        }
        Button {
            assistant.clear()
            navigation.assistantDraft = ""
        } label: {
            Image(systemName: "plus.bubble")
        }
        .buttonStyle(.quiet)
        .tint(Theme.inkMuted)
        .accessibilityLabel("New conversation")
        .help("Start over with an empty conversation")
        .disabled(assistant.turns.isEmpty && !assistant.isStreaming && assistant.error == nil)
    }

    private var detail: String {
        switch navigation.section {
        case .calendar: return " · \(LocalDay(model.calendar.selectedDay))"
        case .projects: return model.projects.detail == nil ? "" : " · Selected project"
        case .notes: return model.document.relativePath == nil ? "" : " · Open note"
        default: return ""
        }
    }

    private var suggestedQuestion: String {
        switch navigation.section {
        case .today: return "What needs my attention today?"
        case .projects: return "What is the current state of this project?"
        case .openLoops: return "Which of my local tasks are due soon?"
        case .notes: return "What does the open note say about this topic?"
        case .calendar: return "What is on my calendar for the selected day?"
        case .assistant: return "What changed since my last project session?"
        case .feed: return "Which of these headlines matter for my projects?"
        case .mail: return "Which flagged messages need a reply?"
        case .reminders: return "Which reminders are due this week?"
        }
    }
}
