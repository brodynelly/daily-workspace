import AppKit
import EventKit
import SwiftUI

/// Authorization state of an EventKit entity, shared by Calendar and Reminders.
enum PermissionStatus: Equatable {
    case notRequested, authorized, denied, restricted, unavailable

    init(_ status: EKAuthorizationStatus) {
        switch status {
        case .notDetermined: self = .notRequested
        case .fullAccess: self = .authorized
        case .denied: self = .denied
        case .restricted: self = .restricted
        case .writeOnly: self = .denied  // write-only access cannot read items
        @unknown default: self = .unavailable
        }
    }

    var label: String {
        switch self {
        case .notRequested: return "Not allowed yet"
        case .authorized: return "Allowed"
        case .denied: return "Denied"
        case .restricted: return "Restricted"
        case .unavailable: return "Unavailable"
        }
    }
}

/// Privacy panes in System Settings.
enum SystemSettingsPane {
    case calendars, reminders, automation

    var url: URL? {
        switch self {
        case .calendars: return URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars")
        case .reminders: return URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Reminders")
        case .automation:
            return URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")
        }
    }

    func open() {
        if let url { NSWorkspace.shared.open(url) }
    }
}

/// One permission flow for Calendar and Reminders, inline: the access state as a badge (tone, mark and words), why
/// access matters (or why it is off), then the one control that changes it (ask, or open System Settings). Nothing
/// is offered when no control can help.
struct PermissionPrompt: View {
    /// The source asking, and the words every permission control uses for it: the same request title, the same
    /// System Settings title and the same "not connected" sentence on every screen.
    enum Kind {
        case calendar, reminders

        var name: String { self == .calendar ? "Calendar" : "Reminders" }
        var pane: SystemSettingsPane { self == .calendar ? .calendars : .reminders }

        /// The request button's title. The source's name is always beside it, so the title does not repeat it.
        static let requestTitle = "Allow access…"
        /// The request button's VoiceOver label, which names the source.
        var requestAccessibilityLabel: String { "Allow \(name) access" }
        /// The button once macOS has denied or restricted access: only System Settings can change it.
        static let openSettingsTitle = "Open System Settings"
        /// The title of a source that was never allowed: "Calendar isn't connected yet".
        var notConnectedTitle: String { "\(name) isn't connected yet" }

        var purpose: String {
            switch self {
            case .calendar: return "See the day's events here, and add or edit events without leaving the app."
            case .reminders:
                return
                    "See incomplete Apple reminders, add to your default list, and mark items complete. Changes sync through your Apple account."
            }
        }
    }

    let kind: Kind
    let status: PermissionStatus
    let request: () async -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s2) {
            StatusBadge(status.label, tone: status.tone)
            Text(explanation)
                .textRole(.bodySmall, lineBox: false)
                .foregroundStyle(Theme.inkMuted)
                .fixedSize(horizontal: false, vertical: true)
            PermissionFixButton(kind: kind, status: status, request: request)
                .buttonStyle(.secondary)
        }
        .accessibilityElement(children: .contain)
    }

    private var explanation: String {
        switch status {
        case .notRequested, .authorized: return kind.purpose
        case .denied: return "\(kind.name) access is off. Notes and tasks still work."
        case .restricted: return "\(kind.name) access is restricted on this Mac. Notes and tasks still work."
        case .unavailable: return "\(kind.name) is unavailable right now."
        }
    }
}

/// The one control that changes a source's access, in the shared words: "Allow access…" (named for VoiceOver)
/// while it was never requested, "Open System Settings" once macOS denied or restricted it, and nothing when no
/// control can help. The caller sets the button style.
struct PermissionFixButton: View {
    let kind: PermissionPrompt.Kind
    let status: PermissionStatus
    let request: () async -> Void

    var body: some View {
        switch status {
        case .notRequested:
            Button(PermissionPrompt.Kind.requestTitle) { Task { await request() } }
                .accessibilityLabel(kind.requestAccessibilityLabel)
                .help("Ask macOS for \(kind.name) access")
        case .denied, .restricted:
            Button(PermissionPrompt.Kind.openSettingsTitle) { kind.pane.open() }
                .help("Open Privacy & Security → \(kind.name) in System Settings")
        case .authorized, .unavailable:
            EmptyView()
        }
    }
}
