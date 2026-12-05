import SwiftUI

/// A read-only snapshot, independent of the Calendar screen's browsed day.
enum QuickPanelCalendarSnapshot: Equatable {
    case access(PermissionStatus)
    case agenda(events: [AgendaEvent], next: AgendaEvent?)
}

/// The caller obtains a fresh snapshot from CalendarService.todayAgenda when showing the panel.
/// Opening settings is always user-initiated; rendering never requests EventKit authorization.
struct QuickPanelCalendar: View {
    let snapshot: QuickPanelCalendarSnapshot
    let openSettings: () -> Void
    private typealias Ink = QuickPanelPascalSkin.Ink

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch snapshot {
            case .access(let status):
                accessState(status)
            case .agenda(let events, let next):
                Text("Today")
                    .panelFont(13, weight: .semibold)
                    .foregroundStyle(Ink.title)
                if events.isEmpty {
                    Text("No events today.")
                        .panelFont(12.5)
                        .foregroundStyle(Ink.empty)
                } else {
                    ForEach(events) { event in
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text(time(for: event))
                                .panelMonoFont(11.5)
                                .monospacedDigit()
                                .foregroundStyle(Ink.meta)
                            Text(event.title)
                                .panelFont(13)
                                .foregroundStyle(Ink.primary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                Text("Next Event")
                    .panelFont(13, weight: .semibold)
                    .foregroundStyle(Ink.title)
                    .padding(.top, 4)
                if let next {
                    Text(next.title)
                        .panelFont(13, weight: .medium)
                        .foregroundStyle(Ink.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(
                        next.isAllDay
                            ? "All day · \(next.start.formatted(date: .abbreviated, time: .omitted))"
                            : next.start.formatted(date: .abbreviated, time: .shortened)
                    )
                    .panelFont(12)
                    .foregroundStyle(Ink.meta)
                } else {
                    Text("No upcoming events in the next 7 days.")
                        .panelFont(12.5)
                        .foregroundStyle(Ink.empty)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func accessState(_ status: PermissionStatus) -> some View {
        switch status {
        case .notRequested:
            Text("Calendar access has not been requested. Connect it in Daily Workspace Settings → Permissions.")
                .panelFont(12.5)
                .foregroundStyle(Ink.footer)
                .fixedSize(horizontal: false, vertical: true)
            actionButton("Open Settings…", action: openSettings)
        case .denied:
            Text("Calendar access is off. Enable it in System Settings → Privacy & Security → Calendars.")
                .panelFont(12.5)
                .foregroundStyle(Ink.footer)
                .fixedSize(horizontal: false, vertical: true)
            actionButton("Open System Settings…") { SystemSettingsPane.calendars.open() }
        case .restricted:
            Text("Calendar access is restricted on this Mac.")
                .panelFont(12.5)
                .foregroundStyle(Ink.footer)
                .fixedSize(horizontal: false, vertical: true)
            actionButton("Open System Settings…") { SystemSettingsPane.calendars.open() }
        case .unavailable:
            Text("Calendar is unavailable right now.")
                .panelFont(12.5)
                .foregroundStyle(Ink.empty)
        case .authorized:
            Text("No calendar events available.")
                .panelFont(12.5)
                .foregroundStyle(Ink.empty)
        }
    }

    private func actionButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .panelFont(12, weight: .medium)
                .foregroundStyle(Ink.title)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Capsule().fill(Ink.header))
                .overlay(Capsule().strokeBorder(Ink.subtleRule, lineWidth: 0.5))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private func time(for event: AgendaEvent) -> String {
        guard !event.isAllDay else { return "All day" }
        let start = event.start.formatted(date: .omitted, time: .shortened)
        let end = event.end.formatted(date: .omitted, time: .shortened)
        return "\(start) – \(end)"
    }
}
