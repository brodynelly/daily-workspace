import DailyCore
import SwiftUI

/// Access to macOS sources and the optional, read-only desktop integrations.
struct PermissionsSettingsView: View {
    @EnvironmentObject private var calendar: CalendarService
    @EnvironmentObject private var reminders: RemindersService
    @EnvironmentObject private var preferences: Preferences
    @EnvironmentObject private var openLoops: OpenLoopsStore

    var body: some View {
        SettingsForm {
            Section {
                PermissionRow(kind: .calendar, status: calendar.status) { await calendar.requestAccess() }
                PermissionRow(kind: .reminders, status: reminders.status) { await reminders.requestAccess() }
            } header: {
                Text("Access")
            } footer: {
                SectionFooter(
                    "What macOS lets the app read. Change it here or in System Settings. Denying either permission never blocks notes or tasks."
                )
            }
            Section {
                Toggle(isOn: $preferences.mailEnabled) {
                    Text("Enable Mail metadata")
                    Text(
                        "Mail Automation lets the app read message subjects, IDs and flagged/unread status. "
                            + "It never reads message bodies or gives Mail data to the Assistant."
                    )
                    .settingsSubtitle()
                }
                .toggleStyle(.switch)
                let permission = Self.mailPermission(enabled: preferences.mailEnabled, state: mailState)
                LabeledContent {
                    StatusBadge(permission.label, tone: permission.tone)
                } label: {
                    Text("Apple Mail Automation")
                    Text(Self.mailPermissionDescription(enabled: preferences.mailEnabled, state: mailState))
                        .settingsSubtitle()
                }
                let source = Self.mailSource(
                    enabled: preferences.mailEnabled, state: mailState,
                    count: openLoops.observations[.mail]?.value.count ?? 0)
                LabeledContent {
                    StatusBadge(source.label, tone: source.tone)
                } label: {
                    Text("Mail source")
                    Text("A permitted read with no matching messages is different from blocked access.")
                        .settingsSubtitle()
                }
            } header: {
                Text("Mail")
            } footer: {
                SectionFooter(
                    "Optional access to flagged messages and unread messages in Important mailboxes. A message "
                        + "changes in Mail only when you press its key (archive, read, flag); replies open in Mail "
                        + "and are never sent from here. macOS asks for Apple Mail Automation only after you enable Mail and a Mail read is requested. "
                        + "If access was denied, change it in System Settings → Privacy & Security → Automation."
                )
            }
            GmailSettingsSection()
            Section {
                Toggle(isOn: $preferences.quickPanelClipboardEnabled) {
                    Text("Clipboard change count")
                    Text("Use the clipboard change count for panel activity; do not read clipboard contents.")
                        .settingsSubtitle()
                }
                .toggleStyle(.switch)
                Toggle(isOn: $preferences.quickPanelTerminalBorderEnabled) {
                    Text("Kitty window border")
                    Text("Allow the panel to change Kitty's window border; never read terminal content.")
                        .settingsSubtitle()
                }
                .toggleStyle(.switch)
            } header: {
                Text("Quick Panel integrations")
            } footer: {
                SectionFooter("Off until you turn each one on.")
            }
        }
        .onAppear {
            calendar.updateStatus()
            reminders.updateStatus()
        }
    }

    /// The Mail source's last observed state, or nil before any Mail read.
    private var mailState: SourceState? { openLoops.observations[.mail]?.state }

    /// Whether macOS let the app read Mail, as far as the last read shows.
    static func mailPermission(enabled: Bool, state: SourceState?) -> (label: String, tone: Tone?) {
        guard enabled, let state else { return ("Not checked", .neutral) }
        switch state {
        case .empty, .populated, .partial: return ("Allowed", .success)
        case .unauthorized: return ("Not allowed", .attention)
        case .unsupported, .unavailable, .uninitialized, .refused: return ("Unknown", .neutral)
        }
    }

    static func mailPermissionDescription(enabled: Bool, state: SourceState?) -> String {
        guard enabled else { return "Mail is off; no Automation permission is requested." }
        guard let state else {
            return "No Mail read has been requested yet; Automation access has not been checked."
        }
        switch state {
        case .empty, .populated, .partial: return "macOS allowed this app to read Mail metadata."
        case .unauthorized: return "macOS has not allowed this app to read Mail."
        case .unsupported, .unavailable, .uninitialized, .refused:
            return "Mail could not be checked; its Automation permission is unknown."
        }
    }

    /// What the last Mail read produced; `count` is the rows it returned.
    static func mailSource(enabled: Bool, state: SourceState?, count: Int) -> (label: String, tone: Tone?) {
        guard enabled else { return ("Off", .neutral) }
        guard let state else { return ("Not read", .neutral) }
        switch state {
        case .empty: return ("No matching messages", .neutral)
        case .populated: return ("\(count) messages", .neutral)
        case .partial: return ("Partial read", .attention)
        case .unauthorized: return ("Access not allowed", .attention)
        case .unsupported: return ("Unsupported", .neutral)
        case .unavailable: return ("Unavailable", .attention)
        case .uninitialized: return ("Not set up", .neutral)
        case .refused: return ("Not read", .neutral)
        }
    }
}

/// Calendar or Reminders: what access gives, the action that changes it (only ever on the person's click), and
/// macOS's answer as a status.
private struct PermissionRow: View {
    let kind: PermissionPrompt.Kind
    let status: PermissionStatus
    let request: () async -> Void

    var body: some View {
        LabeledContent {
            HStack(spacing: Space.s2) {
                switch status {
                case .notRequested:
                    // The source is named beside the button, so the button says only what it does.
                    Button("Allow access…") { Task { await request() } }
                        .buttonStyle(.soft)
                        .help("Ask macOS for access to \(kind.name)")
                        .accessibilityLabel("Allow \(kind.name) access")
                case .denied, .restricted:
                    Button("Open System Settings") { kind.pane.open() }
                        .buttonStyle(.soft)
                        .help("Open Privacy & Security → \(kind.name) in System Settings")
                        .accessibilityLabel("Open System Settings for \(kind.name)")
                case .authorized, .unavailable:
                    EmptyView()
                }
                StatusBadge(status.label, tone: status.tone)
            }
            .fixedSize()
        } label: {
            Text(kind.name)
            Text(description).settingsSubtitle()
        }
    }

    private var description: String {
        switch status {
        case .notRequested, .authorized: return kind.purpose
        case .denied: return "\(kind.name) access is off. Notes and tasks still work."
        case .restricted: return "\(kind.name) access is restricted on this Mac. Notes and tasks still work."
        case .unavailable: return "\(kind.name) is unavailable right now."
        }
    }
}
