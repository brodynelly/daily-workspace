import SwiftUI

/// What the Calendar screen says and offers for each access state. Pure, so it can be tested without a view.
/// The actions match `PermissionEmptyState`: ask while access was never requested, open System Settings when it
/// is denied or restricted, nothing when no control can help.
enum CalendarAccess {
    enum Action: Equatable {
        case request, openSettings

        var title: String {
            switch self {
            case .request: return "Allow access…"
            case .openSettings: return "Open System Settings"
            }
        }

        var help: String {
            switch self {
            case .request: return "Ask macOS for access to Calendar"
            case .openSettings: return "Open Privacy & Security → Calendars in System Settings"
            }
        }
    }

    struct Banner: Equatable {
        let tone: Tone
        /// One sentence: what is missing and why the week is empty.
        let message: String
        let action: Action?
    }

    /// The banner over the dimmed week, or nil once access is allowed.
    static func banner(for status: PermissionStatus) -> Banner? {
        switch status {
        case .authorized:
            return nil
        case .notRequested:
            return Banner(
                tone: status.tone, message: "Calendar isn't connected yet, so events can't be shown.",
                action: .request)
        case .denied:
            return Banner(
                tone: status.tone, message: "Calendar access is off in System Settings, so events can't be shown.",
                action: .openSettings)
        case .restricted:
            return Banner(
                tone: status.tone, message: "Calendar access is restricted on this Mac, so events can't be shown.",
                action: .openSettings)
        case .unavailable:
            return Banner(
                tone: status.tone, message: "Calendar is unavailable right now, so events can't be shown.",
                action: nil)
        }
    }

    /// "New event" appears only once events can be written; it is hidden, not disabled, before that.
    static func offersNewEvent(_ status: PermissionStatus) -> Bool { status == .authorized }
}

/// A compact bar across the top of the Calendar screen while access is not allowed: the access tone's mark, one
/// sentence (what is missing), and the one control that fixes it. Drawn on the bar material, like the accessory
/// bars macOS puts under a toolbar.
struct CalendarAccessBanner: View {
    let banner: CalendarAccess.Banner
    let request: () async -> Void

    var body: some View {
        HStack(alignment: .center, spacing: Space.s2) {
            ToneMark(tone: banner.tone)
            Text(banner.message)
                .textRole(.body, lineBox: false)
                .foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let action = banner.action {
                Button(action.title) { perform(action) }
                    .buttonStyle(.primary)
                    .controlSize(.small)
                    .fixedSize()
                    .help(action.help)
            }
        }
        .padding(.horizontal, Space.s5)
        .padding(.vertical, Space.s2)
        .frame(maxWidth: .infinity, minHeight: Metrics.controlLg + Space.s2)
        .background(.bar)
        .overlay(alignment: .bottom) { Divider() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Calendar access")
    }

    private func perform(_ action: CalendarAccess.Action) {
        switch action {
        case .request: Task { await request() }
        case .openSettings: SystemSettingsPane.calendars.open()
        }
    }
}
