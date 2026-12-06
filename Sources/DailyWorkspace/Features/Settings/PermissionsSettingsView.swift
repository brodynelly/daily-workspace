import DailyCore
import SwiftUI

/// Access to macOS sources and the optional, read-only desktop integrations.
struct PermissionsSettingsView: View {
    @EnvironmentObject private var calendar: CalendarService
    @EnvironmentObject private var reminders: RemindersService
    @EnvironmentObject private var preferences: Preferences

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
