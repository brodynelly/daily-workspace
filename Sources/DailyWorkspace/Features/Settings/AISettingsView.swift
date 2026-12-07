import DailyCore
import SwiftUI

/// Settings → AI's pages: one short form each instead of one long page.
enum AISettingsPage: String, CaseIterable, Hashable {
    case assistant, agent, sentinel, advanced

    var title: String {
        switch self {
        case .assistant: return "Assistant"
        case .agent: return "Agent"
        case .sentinel: return "Sentinel"
        case .advanced: return "Advanced"
        }
    }

    var help: String {
        switch self {
        case .assistant: return "Turn the Assistant on, and choose its provider, key and model"
        case .agent: return "Vault changes, saved chats, memory and routines"
        case .sentinel: return "The background check for holes in your day, and its limits"
        case .advanced: return "Engine, lookup limits, effort, retries and which lookups are offered"
        }
    }
}

/// Settings → AI: the page picker over the chosen page. Assistant holds the provider, its Keychain-only API key
/// and its model ID.
struct AISettingsView: View {
    /// Starts on Assistant each time Settings opens: most links here are about turning it on or adding a key.
    @State private var selection = AISettingsPage.assistant

    var body: some View {
        VStack(spacing: 0) {
            PillTabs(
                options: AISettingsPage.allCases, selection: $selection, title: \.title,
                help: \.help
            )
            .frame(maxWidth: .infinity)
            .padding(.top, Space.s3)
            .accessibilityLabel("AI settings page")
            page
        }
    }

    @ViewBuilder private var page: some View {
        switch selection {
        case .assistant: AIAssistantSettingsPage()
        case .agent: SettingsForm { AIAgentSettingsSection() }
        case .sentinel: SettingsForm { AISentinelSettingsSection() }
        case .advanced: SettingsForm { AIRuntimeSettingsSection() }
        }
    }
}

/// Settings → AI → Assistant: on or off, provider, key and model.
struct AIAssistantSettingsPage: View {
    @EnvironmentObject private var preferences: Preferences
    @EnvironmentObject private var key: AssistantKey

    @State private var newKey = ""
    @State private var keyMessage: String?
    @State private var keyFailed = false
    @State private var isSharing = false
    @State private var shareMessage: String?
    @State private var shareFailed = false

    var body: some View {
        SettingsForm {
            Section("Assistant") {
                Toggle(isOn: $preferences.assistantEnabled) {
                    Text("Enable the Assistant")
                    Text(Self.enableDescription(for: preferences.assistantProvider)).settingsSubtitle()
                }
                .toggleStyle(.switch)
                Picker(selection: $preferences.assistantProvider) {
                    ForEach(AssistantProvider.allCases, id: \.self) { provider in
                        Text(provider.title).tag(provider)
                    }
                } label: {
                    Text("Provider")
                    Text("Changing provider starts a new conversation; keys and model choices remain separate.")
                        .settingsSubtitle()
                }
                .pickerStyle(.menu)
            }
            keySection
            if preferences.assistantProvider == .openRouter {
                luunaKeySection
            }
            Section {
                modelField
            } header: {
                Text("Model")
            } footer: {
                SectionFooter(
                    "The \(preferences.assistantProvider.title) model ID. Changing it starts a new conversation.")
            }
        }
        .onAppear { key.refresh() }
        .onChange(of: preferences.assistantProvider) { _, _ in
            newKey = ""
            keyMessage = nil
            keyFailed = false
            shareMessage = nil
            shareFailed = false
        }
    }

    /// Who receives the Assistant's questions and what it reads, for the provider in use.
    static func enableDescription(for provider: AssistantProvider) -> String {
        "Questions and the notes, tasks and events the Assistant reads are sent to "
            + (provider == .openRouter ? "OpenRouter and its selected model provider." : "Anthropic.")
    }

    /// Where the key is kept, for the provider in use.
    static func keyFooter(for provider: AssistantProvider) -> String {
        provider == .anthropic
            ? "Stored only in the macOS Keychain. Claude subscription OAuth cannot authenticate this app."
            : "Stored only in the macOS Keychain, never in a file or the vault."
    }

    @ViewBuilder private var modelField: some View {
        if preferences.assistantProvider == .anthropic {
            TextField(text: $preferences.assistantModel, prompt: Text(AssistantSession.defaultModel)) {
                Text("Model ID").settingsFieldTitle()
            }
            .font(TextRole.mono.font)
        } else {
            TextField(text: $preferences.openRouterModel, prompt: Text(WorkspaceSettings.defaultOpenRouterModel)) {
                Text("Model ID").settingsFieldTitle()
            }
            .font(TextRole.mono.font)
        }
    }

    private var keySection: some View {
        Section {
            LabeledContent("Status") {
                StatusBadge(keyStatus, tone: key.readError == nil ? .neutral : .danger)
            }
            SecureField("Key", text: $newKey, prompt: Text(key.isSaved ? "Replace the saved key" : "API key"))
                .onSubmit(saveKey)
            HStack(spacing: Space.s2) {
                if let readError = key.readError {
                    ReasonNote(readError, tone: .danger, next: "Unlock the login keychain, then reopen Settings.")
                } else if let keyMessage {
                    if keyFailed {
                        ReasonNote(keyMessage, tone: .danger, next: "Unlock the login keychain, then try again.")
                    } else {
                        Text(keyMessage).foregroundStyle(Theme.inkMuted)
                    }
                }
                Spacer(minLength: Space.s4)
                Button("Remove", action: removeKey)
                    .buttonStyle(.soft)
                    .disabled(!key.isSaved)
                Button(key.isSaved ? "Replace" : "Save", action: saveKey)
                    .buttonStyle(.primary)
                    .disabled(newKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        } header: {
            Text("\(preferences.assistantProvider.title) API key")
        } footer: {
            SectionFooter(Self.keyFooter(for: preferences.assistantProvider))
        }
    }

    /// Hands the saved OpenRouter key to Luuna (`LuunaCredentialSharer`), so the Luuna engine needs no second copy.
    private var luunaKeySection: some View {
        Section {
            HStack(spacing: Space.s2) {
                if let shareMessage {
                    if shareFailed {
                        ReasonNote(shareMessage, tone: .danger)
                    } else {
                        Text(shareMessage).foregroundStyle(Theme.inkMuted)
                    }
                }
                Spacer(minLength: Space.s4)
                Button(isSharing ? "Saving in Luuna…" : "Use this key in Luuna", action: shareKeyWithLuuna)
                    .buttonStyle(.soft)
                    .disabled(!key.isSaved || isSharing)
            }
        } header: {
            Text("Luuna")
        } footer: {
            SectionFooter(
                "Saves the OpenRouter key above in Luuna's own Keychain entry (lu auth set OPENROUTER_API_KEY), so "
                    + "the Luuna engine runs your OpenRouter model. Luuna uses it from its next restart.")
        }
    }

    private func shareKeyWithLuuna() {
        isSharing = true
        shareMessage = nil
        Task {
            defer { isSharing = false }
            do {
                guard let saved = try await key.savedOpenRouterKey(), !saved.isEmpty else {
                    throw LuunaCredentialShareFailure.invalidKey
                }
                try await LuunaCredentialSharer().shareOpenRouterKey(saved)
                shareFailed = false
                shareMessage = "Saved in Luuna. Luuna uses it once its runtime restarts."
            } catch let failure as LuunaCredentialShareFailure {
                shareFailed = true
                shareMessage = failure.message
            } catch is CancellationError {
                return
            } catch {
                shareFailed = true
                shareMessage = "The key could not be read from the Keychain."
            }
        }
    }

    private var keyStatus: String {
        if key.isChecking { return "Checking Keychain" }
        if key.readError != nil { return "Unreadable" }
        return key.isSaved ? "Saved" : "Not set"
    }

    private func saveKey() {
        let trimmed = newKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        do {
            try key.save(trimmed)
            newKey = ""
            keyFailed = false
            keyMessage = "The key is saved in the Keychain."
        } catch {
            keyFailed = true
            keyMessage = "The key could not be saved in the Keychain: \(error.localizedDescription)"
        }
    }

    private func removeKey() {
        do {
            try key.remove()
            keyFailed = false
            keyMessage = "The key was removed from the Keychain."
        } catch {
            keyFailed = true
            keyMessage = "The key could not be removed: \(error.localizedDescription)"
        }
    }
}
