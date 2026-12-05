import SwiftUI

/// The week as a time grid with the month and the selected day's agenda beside it (in a popover from the month
/// title when the window is narrow). The grid is always laid out: while Calendar access is not allowed, a compact
/// bar says why and offers the fix over a dimmed, empty week, and "New event" is hidden.
struct CalendarView: View {
    @EnvironmentObject private var calendar: CalendarService
    @EnvironmentObject private var preferences: Preferences
    @State private var creating = false
    @State private var showingMonth = false

    /// The narrowest week that still reads at a glance; below it plus the rail, the month moves into a popover.
    private static let minimumWeekWidth: CGFloat = 640
    private static let monthPopoverHeight: CGFloat = 460

    private var authorized: Bool { calendar.status == .authorized }
    private var week: DateInterval? { Calendar.current.dateInterval(of: .weekOfYear, for: calendar.selectedDay) }

    var body: some View {
        VStack(spacing: 0) {
            if let banner = CalendarAccess.banner(for: calendar.status) {
                CalendarAccessBanner(banner: banner) { await calendar.requestAccess() }
            }
            GeometryReader { geometry in
                let inlineMonth = geometry.size.width >= Self.minimumWeekWidth + Metrics.sidebarWidth
                HStack(spacing: 0) {
                    VStack(alignment: .leading, spacing: 0) {
                        monthHeader(inlineMonth: inlineMonth)
                        // The week on a Playground card, clipped inside its outline.
                        weekGrid
                            .clipShape(
                                RoundedRectangle(cornerRadius: Radius.lg - Metrics.edgeWidth, style: .continuous)
                            )
                            .cardContainer(inset: Metrics.edgeWidth)
                            .padding(.horizontal, Space.s4)
                            .padding(.bottom, Space.s3)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    if inlineMonth {
                        Divider()
                        CalendarMonthRail().frame(width: Metrics.sidebarWidth)
                    }
                }
            }
        }
        .background(Theme.surface)
        .focusable()
        .focusEffectDisabled()
        .onKeyPress(characters: CharacterSet(charactersIn: CalendarKey.characters)) { press in
            guard press.modifiers.isEmpty, let key = CalendarKey(press.characters) else { return .ignored }
            handle(key)
            return .handled
        }
        .screenTitle(AppSection.calendar.title)
        .screenToolbar { toolbarItems }
        .sheet(isPresented: $creating) { EventEditorView(event: nil) }
        .onAppear {
            calendar.startWeekObservation()
            calendar.reload()
        }
        .onDisappear { calendar.stopWeekObservation() }
    }

    @ViewBuilder private var weekGrid: some View {
        if let week {
            if authorized {
                CalendarWeekView(week: week, events: calendar.weekEvents, selectedDay: calendar.selectedDay) {
                    calendar.show(day: $0)
                }
            } else {
                // The same grid, empty and dimmed: the screen keeps its shape and the bar above says why.
                CalendarWeekView(week: week, events: [], selectedDay: calendar.selectedDay, dimmed: true) { _ in }
                    .disabled(true)
                    .accessibilityHidden(true)
            }
        }
    }

    // MARK: Toolbar

    /// Previous week, Today and next week, then New event once events can be written. Keyboard shortcuts and
    /// their help come from the shortcut catalog, so a rebinding shows here.
    @ViewBuilder private var toolbarItems: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            // Read from now, not the week on screen, so browsing another week keeps the next meeting's Join.
            if let upcoming = calendar.upcomingEvents(days: 1, at: context.date),
                let meeting = NextMeeting.find(in: upcoming, now: context.date)
            {
                NextMeetingButton(meeting: meeting, now: context.date)
            }
        }
        Button {
            move(by: -7)
        } label: {
            Label("Previous week", systemImage: "chevron.left")
        }
        .help(shortcutHelp("Previous week", id: "calendar.previousWeek"))
        .keyboardShortcut(
            KeyboardShortcutCatalog.binding(for: "calendar.previousWeek", preferences: preferences)?.menuShortcut)
        Button("Today") { calendar.show(day: Date()) }
            .help("Show today (t). j and k move a day, n and p a week, c adds an event")
            .disabled(Calendar.current.isDateInToday(calendar.selectedDay))
        Button {
            move(by: 7)
        } label: {
            Label("Next week", systemImage: "chevron.right")
        }
        .help(shortcutHelp("Next week", id: "calendar.nextWeek"))
        .keyboardShortcut(
            KeyboardShortcutCatalog.binding(for: "calendar.nextWeek", preferences: preferences)?.menuShortcut)
        if CalendarAccess.offersNewEvent(calendar.status) {
            Button {
                creating = true
            } label: {
                Label("New event", systemImage: "plus")
            }
            .help("Add an event to Apple Calendar")
        }
    }

    // MARK: Month title

    /// The month as the page's leading title ("**November** 2026"). At narrow widths it opens the month rail.
    @ViewBuilder private func monthHeader(inlineMonth: Bool) -> some View {
        Group {
            if inlineMonth {
                monthTitle
            } else {
                Button {
                    showingMonth.toggle()
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: Space.s2) {
                        monthTitle
                        Image(systemName: "chevron.down")
                            .font(.system(size: TextRole.body.size, weight: .semibold))
                            .foregroundStyle(Theme.inkMuted)
                            .accessibilityHidden(true)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Choose a day and see its events")
                .accessibilityHint("Choose a day and see its events")
                .popover(isPresented: $showingMonth, arrowEdge: .bottom) {
                    CalendarMonthRail().frame(width: Metrics.sidebarWidth, height: Self.monthPopoverHeight)
                }
            }
        }
        .padding(.horizontal, Space.s5)
        .padding(.top, Space.s4)
        .padding(.bottom, Space.s3)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var monthTitle: some View {
        let day = calendar.selectedDay
        let month = Text(day, format: .dateTime.month(.wide))
        let year = Text(day, format: .dateTime.year()).fontWeight(.regular)
        return Text("\(month) \(year)")
            .textRole(.pageTitle, lineBox: false)
            .foregroundStyle(Theme.ink)
            .accessibilityAddTraits(.isHeader)
    }

    private func shortcutHelp(_ title: String, id: String) -> String {
        guard let binding = KeyboardShortcutCatalog.binding(for: id, preferences: preferences) else { return title }
        return "\(title) (\(KeyboardShortcutCatalog.label(for: binding)))"
    }

    private func handle(_ key: CalendarKey) {
        switch key {
        case .move(let days): move(by: days)
        case .today: calendar.show(day: Date())
        case .newEvent: if CalendarAccess.offersNewEvent(calendar.status) { creating = true }
        }
    }

    private func move(by days: Int) {
        if let next = Calendar.current.date(byAdding: .day, value: days, to: calendar.selectedDay) {
            calendar.show(day: next)
        }
    }
}
