import DailyCore
import SwiftUI

/// Setup's words that depend on a state, kept pure so tests can read them.
enum OnboardingCopy {
    /// Why Calendar access matters in its current state, then what changes it (the box's button, when one can).
    static func calendar(_ status: PermissionStatus) -> String {
        switch status {
        case .notRequested: return "macOS asks once before the app can read your calendars."
        case .authorized: return "Your events appear in Today and Calendar."
        case .denied, .restricted, .unavailable:
            return CalendarAccess.banner(for: status)?.message ?? "\(PermissionPrompt.Kind.calendar.notConnectedTitle)."
        }
    }

    /// Where Calendar access is changed after setup.
    static func calendarFootnote(_ status: PermissionStatus) -> String {
        status == .authorized
            ? "You can review this access later in Settings → Permissions."
            : "Optional. You can allow access later in Settings → Permissions."
    }

    /// Where the vault is changed after setup.
    static func vaultFootnote(_ state: VaultSession.State) -> String {
        if case .available = state { return "You can choose a different vault later in Settings → Vault." }
        return "You can also choose it later in Settings → Vault."
    }

    /// What the Assistant would send, and to whom, once turned on.
    static func assistantDisclosure(for provider: AssistantProvider) -> String {
        let recipient = provider == .openRouter ? "OpenRouter and its selected model provider" : "Anthropic"
        return "When you turn it on, your questions and the notes, tasks and events it reads are sent to \(recipient)."
    }

    /// The Assistant's switch as a status word. Neither is evidence of a working connection, so neither is green.
    static func assistantStatus(enabled: Bool) -> String { enabled ? "On" : "Off" }
}

/// Page 1: what the app is.
struct OnboardingWelcomeStep: View {
    var body: some View {
        OnboardingPage(
            systemImage: "sun.max", title: "Welcome to Daily Workspace",
            lead: "One window over the systems that already own your day."
        ) {
            VStack(alignment: .leading, spacing: Space.s4) {
                OnboardingPoint(
                    systemImage: "tray.2", title: "Nothing is moved or copied",
                    text: "Notes stay Markdown files in your vault, and events stay in Calendar.")
                OnboardingPoint(
                    systemImage: "tag", title: "Every item shows its source",
                    text: "Each note, task and event says where it comes from and its status there.")
                OnboardingPoint(
                    systemImage: "list.number", title: "Three short steps",
                    text:
                        "Choose your vault, then decide about Calendar and the AI assistant. You can change each later in Settings."
                )
            }
            .padding(.top, Space.s1)
        }
    }
}

/// An icon, a short title and one sentence.
private struct OnboardingPoint: View {
    let systemImage: String
    let title: String
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: Space.s3) {
            Image(systemName: systemImage)
                .iconRole(.leading)
                .foregroundStyle(Theme.ink)
                .frame(width: Metrics.controlLg, height: Metrics.controlLg)
                .background(RoundedRectangle(cornerRadius: Radius.md, style: .continuous).fill(Theme.softFill))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Space.sHalf) {
                Text(title)
                    .textRole(.bodyStrong, lineBox: false)
                    .foregroundStyle(Theme.ink)
                Text(text)
                    .textRole(.bodySmall, lineBox: false)
                    .foregroundStyle(Theme.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Page 2: the vault, through the same security-scoped bookmark chooser as Settings → Vault. The chosen folder is
/// shown whole; a folder that cannot be used says why, as everywhere else.
struct OnboardingVaultStep: View {
    @EnvironmentObject private var vaultSession: VaultSession
    @ObservedObject var flow: OnboardingFlow

    var body: some View {
        OnboardingPage(
            systemImage: "folder", title: "Choose your vault",
            lead:
                "Daily Workspace reads and writes the Markdown notes in your Obsidian vault. It never moves, renames or deletes a file."
        ) {
            OnboardingStatusBox {
                HStack(alignment: .firstTextBaseline, spacing: Space.s1Half) {
                    ToneMark(tone: vaultSession.state.statusTone)
                    Text(vaultSession.state.statusLabel)
                        .textRole(.bodyStrong, lineBox: false)
                        .foregroundStyle(Theme.ink)
                }
                .accessibilityElement(children: .combine)
                detail
                Button(AppCommand.chooseVault.title) { flow.chooseVault() }
                    .buttonStyle(.soft)
                    .padding(.top, Space.s1)
            }
            OnboardingFootnote(OnboardingCopy.vaultFootnote(vaultSession.state))
        }
    }

    @ViewBuilder private var detail: some View {
        if case .available(let url) = vaultSession.state {
            Text(verbatim: url.path)
                .font(TextRole.mono.font)
                .foregroundStyle(Theme.inkBody)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .help(url.path)
                .accessibilityLabel("Vault folder")
                .accessibilityValue(Text(verbatim: url.path))
        } else {
            Text(vaultSession.state.statusDetail)
                .textRole(.bodySmall, lineBox: false)
                .foregroundStyle(Theme.inkMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Page 3: Calendar access, optional. Asks only when the person clicks Allow access…, through the same request
/// as the Calendar screen; the result shows as the access tone, mark and words.
struct OnboardingCalendarStep: View {
    @EnvironmentObject private var calendar: CalendarService
    @ObservedObject var flow: OnboardingFlow

    var body: some View {
        OnboardingPage(
            systemImage: "calendar", title: "Show your calendar",
            lead: "See today's events and your week beside your notes. Events stay in Calendar."
        ) {
            OnboardingStatusBox {
                HStack(alignment: .firstTextBaseline, spacing: Space.s2) {
                    Text("Calendar access")
                        .textRole(.bodyStrong, lineBox: false)
                        .foregroundStyle(Theme.ink)
                    Spacer(minLength: Space.s2)
                    StatusBadge(calendar.status.label, tone: calendar.status.tone)
                }
                .accessibilityElement(children: .combine)
                Text(OnboardingCopy.calendar(calendar.status))
                    .textRole(.bodySmall, lineBox: false)
                    .foregroundStyle(Theme.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
                if let action = CalendarAccess.banner(for: calendar.status)?.action {
                    Button(action.title) { perform(action) }
                        .buttonStyle(.soft)
                        .disabled(flow.isRequestingCalendar)
                        .padding(.top, Space.s1)
                }
            }
            OnboardingFootnote(OnboardingCopy.calendarFootnote(calendar.status))
        }
        .onAppear { calendar.updateStatus() }
    }

    private func perform(_ action: CalendarAccess.Action) {
        switch action {
        case .request: Task { await flow.requestCalendarAccess() }
        case .openSettings: flow.openCalendarPrivacySettings()
        }
    }
}

/// Page 4: the AI assistant, off by default. Says what would be sent where, and opens Settings › AI; no key is
/// entered here.
struct OnboardingAssistantStep: View {
    @EnvironmentObject private var preferences: Preferences
    @ObservedObject var flow: OnboardingFlow

    var body: some View {
        OnboardingPage(
            systemImage: "sparkles", title: "AI assistant",
            lead: "Ask about your notes, tasks and events, and see the records behind each answer."
        ) {
            OnboardingStatusBox {
                HStack(alignment: .firstTextBaseline, spacing: Space.s2) {
                    Text("Assistant")
                        .textRole(.bodyStrong, lineBox: false)
                        .foregroundStyle(Theme.ink)
                    Spacer(minLength: Space.s2)
                    StatusBadge(OnboardingCopy.assistantStatus(enabled: preferences.assistantEnabled), tone: .neutral)
                }
                .accessibilityElement(children: .combine)
                Text(OnboardingCopy.assistantDisclosure(for: preferences.assistantProvider))
                    .textRole(.bodySmall, lineBox: false)
                    .foregroundStyle(Theme.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Open AI settings") { flow.openAISettings() }
                    .buttonStyle(.soft)
                    .help("Finish setup and open Settings → AI")
                    .padding(.top, Space.s1)
            }
            OnboardingFootnote("You add an API key in Settings → AI. It is kept only in the macOS Keychain.")
        }
    }
}
