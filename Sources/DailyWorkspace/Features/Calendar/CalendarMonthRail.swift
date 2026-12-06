import SwiftUI

/// The month to pick a day from, then the selected day's agenda. Beside the week at wide widths, in a popover from the month title at
/// narrow ones. It owns no calendar data and offers no control it cannot honour.
struct CalendarMonthRail: View {
    @EnvironmentObject private var calendar: CalendarService
    @State private var displayedMonth = Date()

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s5) {
            VStack(alignment: .leading, spacing: Space.s4) {
                header
                CalendarMonthGrid(month: displayedMonth, selectedDay: calendar.selectedDay, today: Date()) {
                    calendar.show(day: $0)
                }
            }
            .cardContainer(inset: Space.s4)
            VStack(alignment: .leading, spacing: Space.s3) {
                Text(calendar.selectedDay, format: .dateTime.weekday(.wide).month(.wide).day())
                    .textRole(.sectionTitle, lineBox: false)
                    .foregroundStyle(Theme.ink)
                    .accessibilityAddTraits(.isHeader)
                dayAgenda
            }
            .cardContainer(inset: Space.s4)
            Spacer(minLength: 0)
        }
        .padding(Space.s5)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.surface)
        .onAppear { displayedMonth = calendar.selectedDay }
        .onChange(of: calendar.selectedDay) { _, newDay in displayedMonth = newDay }
    }

    private var header: some View {
        HStack(spacing: Space.s1) {
            Text(displayedMonth, format: .dateTime.month(.wide).year())
                .textRole(.sectionTitle, lineBox: false)
                .foregroundStyle(Theme.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                moveMonth(-1)
            } label: {
                Image(systemName: "chevron.left")
            }
            .accessibilityLabel("Previous month")
            .help("Previous month")
            Button {
                moveMonth(1)
            } label: {
                Image(systemName: "chevron.right")
            }
            .accessibilityLabel("Next month")
            .help("Next month")
        }
        .buttonStyle(.quiet)
        .controlSize(.small)
    }

    /// The selected day's events; a source that cannot be read says so instead of reading as a free day.
    @ViewBuilder private var dayAgenda: some View {
        if calendar.status != .authorized {
            Text(PermissionPrompt.Kind.calendar.notConnectedTitle)
                .textRole(.bodySmall, lineBox: false)
                .foregroundStyle(Theme.inkMuted)
        } else if calendar.events.isEmpty {
            Text("No events")
                .textRole(.bodySmall, lineBox: false)
                .foregroundStyle(Theme.inkMuted)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(calendar.events) { event in
                        AgendaEventRow(event: event, style: .rail)
                    }
                }
            }
            .accessibilityLabel("Events on \(calendar.selectedDay.formatted(date: .complete, time: .omitted))")
        }
    }

    private func moveMonth(_ offset: Int) {
        if let next = Calendar.current.date(byAdding: .month, value: offset, to: displayedMonth) {
            displayedMonth = next
        }
    }
}

/// A month as macOS draws its small calendars: very short weekday letters, then the weeks. Today's date sits in
/// an accent circle, the selected day in a solid highlight circle, hovered days in a soft pill, and days of
/// neighbouring months in muted ink.
struct CalendarMonthGrid: View {
    let month: Date
    let selectedDay: Date
    let today: Date
    let select: (Date) -> Void

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 0), count: 7)

    var body: some View {
        LazyVGrid(columns: columns, spacing: Space.sHalf) {
            ForEach(CalendarMonthLayout.weekdaySymbols(), id: \.offset) { symbol in
                Text(verbatim: symbol.element)
                    .textRole(.caption, lineBox: false)
                    .foregroundStyle(Theme.inkMuted)
                    .accessibilityHidden(true)
            }
            ForEach(CalendarMonthLayout.days(showing: month), id: \.self) { day in
                let system = Calendar.current
                CalendarMonthDayCell(
                    day: day,
                    isToday: system.isDate(day, inSameDayAs: today),
                    isSelected: system.isDate(day, inSameDayAs: selectedDay),
                    inMonth: system.isDate(day, equalTo: month, toGranularity: .month)
                ) { select(day) }
            }
        }
    }
}

private struct CalendarMonthDayCell: View {
    let day: Date
    let isToday: Bool
    let isSelected: Bool
    let inMonth: Bool
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false

    private static let cell: CGFloat = Metrics.controlMd

    var body: some View {
        Button(action: action) {
            Text(day, format: .dateTime.day())
                .textRole(.bodySmall, lineBox: false)
                .fontWeight(isToday || isSelected ? .semibold : .regular)
                .monospacedDigit()
                .foregroundStyle(foregroundColor)
                .frame(width: Self.cell, height: Self.cell)
                .background {
                    if let fill = backgroundFill {
                        Circle().fill(fill)
                    }
                }
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .animation(Motion.stateChange(reduceMotion: reduceMotion), value: hovered)
        .accessibilityLabel(day.formatted(date: .complete, time: .omitted))
        .accessibilityValue(isToday ? "Today" : "")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var foregroundColor: Color {
        if isToday { return Theme.inkOnAccent }
        if isSelected { return Theme.inkOnHighlight }
        return inMonth ? Theme.ink : Theme.inkMuted
    }

    private var backgroundFill: Color? {
        if isToday { return Theme.accent }
        if isSelected { return Theme.highlight }
        return hovered ? Theme.softFill : nil
    }
}

/// The days a month grid shows: whole weeks from the one holding the 1st to the one holding the last day.
enum CalendarMonthLayout {
    static func days(showing month: Date, calendar: Calendar = .current) -> [Date] {
        guard let interval = calendar.dateInterval(of: .month, for: month),
            let firstWeek = calendar.dateInterval(of: .weekOfYear, for: interval.start),
            let last = calendar.date(byAdding: .day, value: -1, to: interval.end),
            let finalWeek = calendar.dateInterval(of: .weekOfYear, for: last)
        else { return [] }
        let count = calendar.dateComponents([.day], from: firstWeek.start, to: finalWeek.end).day ?? 0
        return (0..<count).compactMap { calendar.date(byAdding: .day, value: $0, to: firstWeek.start) }
    }

    /// "S M T W T F S", starting on the calendar's first weekday.
    static func weekdaySymbols(calendar: Calendar = .current) -> [(offset: Int, element: String)] {
        let symbols = calendar.veryShortStandaloneWeekdaySymbols
        return (0..<7).map { index in
            (index, symbols[(calendar.firstWeekday - 1 + index) % 7])
        }
    }
}
