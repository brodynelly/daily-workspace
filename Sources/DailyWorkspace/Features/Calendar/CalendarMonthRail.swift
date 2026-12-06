import SwiftUI

/// The month to pick a day from, then the selected day's agenda, each on its own Playroom card (the month in the
/// Calendar wash, the day in sky, as on Today). Beside the week at wide widths, in a popover from the month title at
/// narrow ones. It owns no calendar data and offers no control it cannot honour.
struct CalendarMonthRail: View {
    @EnvironmentObject private var calendar: CalendarService
    @State private var displayedMonth = Date()

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s3) {
            VStack(alignment: .leading, spacing: Space.s3) {
                header
                CalendarMonthGrid(month: displayedMonth, selectedDay: calendar.selectedDay, today: Date()) {
                    calendar.show(day: $0)
                }
            }
            .washCard(AppSection.calendar.wash, inset: Space.s3)
            VStack(alignment: .leading, spacing: Space.s2) {
                Text(calendar.selectedDay, format: .dateTime.weekday(.wide).month(.wide).day())
                    .textRole(.sectionTitle, lineBox: false)
                    .foregroundStyle(Theme.ink)
                    .accessibilityAddTraits(.isHeader)
                dayAgenda
            }
            .washCard(.sky, inset: Space.s3)
            Spacer(minLength: 0)
        }
        .padding(Space.s4)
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
/// an outlined accent circle, the selected day in an outlined raised one, days of the neighbouring months in the
/// muted ink.
struct CalendarMonthGrid: View {
    let month: Date
    let selectedDay: Date
    let today: Date
    let select: (Date) -> Void

    private static let cell: CGFloat = 24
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
                dayCell(day)
            }
        }
    }

    private func dayCell(_ day: Date) -> some View {
        let system = Calendar.current
        let isToday = system.isDate(day, inSameDayAs: today)
        let isSelected = system.isDate(day, inSameDayAs: selectedDay)
        let inMonth = system.isDate(day, equalTo: month, toGranularity: .month)
        return Button {
            select(day)
        } label: {
            Text(day, format: .dateTime.day())
                .textRole(.bodySmall, lineBox: false)
                .fontWeight(isToday || isSelected ? .semibold : .regular)
                .monospacedDigit()
                .foregroundStyle(isToday ? Theme.inkOnAccent : inMonth ? Theme.ink : Theme.inkMuted)
                .frame(width: Self.cell, height: Self.cell)
                .background {
                    if isToday {
                        Circle().fill(Theme.accent).overlay(Circle().strokeBorder(Theme.edge, lineWidth: 1))
                    } else if isSelected {
                        Circle().fill(Theme.surfaceRaised).overlay(Circle().strokeBorder(Theme.edge, lineWidth: 1))
                    }
                }
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(day.formatted(date: .complete, time: .omitted))
        .accessibilityValue(isToday ? "Today" : "")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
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
