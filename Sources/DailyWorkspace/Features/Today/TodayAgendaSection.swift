import SwiftUI

/// Today's events as list rows (time, calendar colour, title, calendar), or the Calendar connect state while access
/// is not allowed. Events that are over are drawn quieter; the current one says "Now" and the next one how soon it
/// starts (`AgendaTiming`), so the day reads against the clock at a glance. Events are shown only once the calendar service holds today, never another day's agenda. Rows
/// here are read-only; events are edited on the Calendar screen.
struct TodayAgendaSection: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var calendar: CalendarService

    var body: some View {
        TodaySection("Agenda", wash: Wash.sky.color) {
            TodayLink("Calendar", accessibilityLabel: "Open Calendar") { model.navigation.section = .calendar }
        } content: {
            if calendar.status == .authorized {
                let events = Self.events(of: calendar)
                if events.isEmpty {
                    Text("No events today.")
                        .textRole(.bodySmall, lineBox: false)
                        .foregroundStyle(Theme.inkMuted)
                        .padding(.vertical, Space.s2)
                } else {
                    // Re-read the clock each minute, so "Now" and "Next · in 5 min" stay true while the page is open.
                    TimelineView(.everyMinute) { context in
                        let timings = AgendaTiming.classify(events, now: context.date)
                        TodayRows(events) {
                            AgendaEventRow(event: $0, style: .list, editable: false, timing: timings[$0.id])
                        }
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel("Today's events")
                }
                if let updated {
                    Text(updated)
                        .textRole(.caption, lineBox: false)
                        .foregroundStyle(Theme.inkMuted)
                        .monospacedDigit()
                }
            } else {
                CalendarConnect(status: calendar.status) { await calendar.requestAccess() }
            }
        }
    }

    /// The calendar service's events when it shows today; none while it still shows another day.
    @MainActor
    static func events(of calendar: CalendarService, now: Date = Date()) -> [AgendaEvent] {
        Calendar.current.isDate(calendar.selectedDay, inSameDayAs: now) ? calendar.events : []
    }

    private var updated: String? {
        guard calendar.status == .authorized, let refreshed = calendar.lastRefreshed else { return nil }
        return "Updated \(refreshed.formatted(date: .omitted, time: .shortened))"
    }
}

/// Calendar access as a compact permission state where the events would be: what is missing, why it matters, then
/// the one control that fixes it. A secondary button: Capture is Today's one accent action.
private struct CalendarConnect: View {
    let status: PermissionStatus
    let request: () async -> Void

    var body: some View {
        EmptyState(title, description: description, systemImage: "calendar", tone: status.tone) {
            switch status {
            case .notRequested:
                Button(CalendarAccess.Action.request.title) { Task { await request() } }
                    .buttonStyle(.secondary)
                    .help(CalendarAccess.Action.request.help)
            case .denied, .restricted:
                Button(CalendarAccess.Action.openSettings.title) { SystemSettingsPane.calendars.open() }
                    .buttonStyle(.secondary)
                    .help(CalendarAccess.Action.openSettings.help)
            case .authorized, .unavailable:
                EmptyView()
            }
        }
    }

    private var title: String {
        switch status {
        case .notRequested: return PermissionPrompt.Kind.calendar.notConnectedTitle
        case .denied: return "Calendar access is off"
        case .restricted: return "Calendar access is restricted"
        case .authorized, .unavailable: return "Calendar is unavailable"
        }
    }

    private var description: String {
        switch status {
        case .notRequested: return "Allow access to see today's events here. Notes and tasks work without it."
        case .denied: return "Turn on Calendar access in System Settings to see today's events here."
        case .restricted: return "Calendar access is restricted on this Mac. Notes and tasks still work."
        case .authorized, .unavailable: return "Calendar could not be read right now."
        }
    }
}
