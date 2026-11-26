import SwiftUI

/// The week as a time grid, after macOS Calendar: a header of days (today's date in the accent, the selected day
/// shaded), an all-day row, then 24 hours that scroll and open on the working morning. Hairlines between hours and
/// days; events as blocks tinted in their calendar's colour with a leading bar; the current time as an accent line
/// across today and its time on the axis. Laid out the same with no events (Calendar not connected), so the screen
/// keeps its shape.
struct CalendarWeekView: View {
    let week: DateInterval
    let events: [AgendaEvent]
    let selectedDay: Date
    let select: (Date) -> Void

    @State private var now = Date()
    /// The hours' width inside the scroll view, which a legacy scroll bar narrows; the header and the all-day row
    /// take the same width so their columns line up with the hours'.
    @State private var gridWidth: CGFloat?

    private var days: [Date] { CalendarGrid.days(of: week) }
    private var nowMinute: Int? {
        days.contains { Calendar.current.isDate($0, inSameDayAs: now) } ? CalendarGrid.minute(of: now) : nil
    }

    var body: some View {
        VStack(spacing: 0) {
            header.alignedToGrid(gridWidth)
            Divider()
            allDayRow.alignedToGrid(gridWidth)
            Divider()
            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    HStack(alignment: .top, spacing: 0) {
                        timeAxis
                        ForEach(days, id: \.self) { dayColumn($0) }
                    }
                    .padding(.top, CalendarGrid.topInset)
                    .padding(.bottom, Space.s2)
                    .background(alignment: .topLeading) { hourAnchors }
                    .background {
                        GeometryReader { Color.clear.preference(key: GridWidthKey.self, value: $0.size.width) }
                    }
                }
                .onPreferenceChange(GridWidthKey.self) { width in
                    gridWidth = width > 0 ? width : nil
                }
                .onAppear {
                    // After the first layout, or the scroll view has no content height to scroll in yet.
                    DispatchQueue.main.async { proxy.scrollTo(CalendarGrid.openingHour, anchor: .top) }
                }
            }
        }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                now = Date()
            }
        }
    }

    // MARK: Header and all-day row

    private var header: some View {
        HStack(spacing: 0) {
            Color.clear.frame(width: CalendarGrid.timeWidth, height: 0)
            ForEach(days, id: \.self) { day in
                CalendarDayHeader(
                    day: day, isToday: Calendar.current.isDate(day, inSameDayAs: now),
                    isSelected: Calendar.current.isDate(day, inSameDayAs: selectedDay)
                ) { select(day) }
            }
        }
    }

    private var allDayRow: some View {
        HStack(alignment: .top, spacing: 0) {
            Text("all-day")
                .textRole(.caption, lineBox: false)
                .foregroundStyle(Theme.inkMuted)
                .frame(width: CalendarGrid.timeWidth - Space.s2, alignment: .trailing)
                .padding(.trailing, Space.s2)
                .padding(.top, Space.s1Half)
            ForEach(days, id: \.self) { day in
                VStack(alignment: .leading, spacing: Space.sHalf) {
                    ForEach(CalendarGrid.allDay(events, on: day)) { event in
                        CalendarEventBlock(event: event, lines: 1)
                    }
                }
                .padding(Space.sHalf)
                .frame(maxWidth: .infinity, minHeight: Space.s6, alignment: .topLeading)
                .overlay(alignment: .leading) { GridLine(axis: .vertical) }
            }
        }
    }

    // MARK: Hours

    /// Hour labels on the hour lines, and the current time in the accent while this week holds today.
    private var timeAxis: some View {
        ZStack(alignment: .topTrailing) {
            Color.clear
            ForEach(0..<24, id: \.self) { hour in
                if CalendarGrid.showsLabel(hour: hour, nowMinute: nowMinute) {
                    Text(Calendar.current.date(from: DateComponents(hour: hour)) ?? Date(), format: .dateTime.hour())
                        .textRole(.caption, lineBox: false)
                        .foregroundStyle(Theme.inkMuted)
                        .offset(y: CalendarGrid.y(minute: hour * 60) - CalendarGrid.labelCenter)
                }
            }
            if let nowMinute {
                Text(now, format: .dateTime.hour().minute())
                    .textRole(.caption, lineBox: false)
                    .fontWeight(.semibold)
                    .foregroundStyle(Theme.accentText)
                    .monospacedDigit()
                    .offset(y: CalendarGrid.y(minute: nowMinute) - CalendarGrid.labelCenter)
                    .accessibilityLabel(Text("Now, \(now.formatted(date: .omitted, time: .shortened))"))
            }
        }
        .padding(.trailing, Space.s2)
        .frame(width: CalendarGrid.timeWidth, height: CalendarGrid.dayHeight, alignment: .topTrailing)
    }

    /// One invisible row per hour, starting just above its line, so the grid can scroll to an hour with its label.
    private var hourAnchors: some View {
        VStack(spacing: 0) {
            ForEach(0..<24, id: \.self) { hour in
                Color.clear.frame(height: CalendarGrid.hourHeight).id(hour)
            }
        }
        .accessibilityHidden(true)
    }

    private func dayColumn(_ day: Date) -> some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            ZStack(alignment: .topLeading) {
                HourLines()
                ForEach(CalendarWeekPlacement.place(CalendarGrid.timed(events, on: day), on: day)) { placement in
                    let lanes = CGFloat(placement.lanes)
                    let height = CalendarGrid.blockHeight(minutes: placement.duration)
                    CalendarEventBlock(event: placement.event, lines: CalendarGrid.titleLines(height: height))
                        .frame(width: max(0, width / lanes - Space.s1), height: height, alignment: .topLeading)
                        .offset(
                            x: CGFloat(placement.lane) * width / lanes + Space.sHalf,
                            y: CalendarGrid.y(minute: placement.minute) + Metrics.borderWidth)
                }
                if let nowMinute, Calendar.current.isDate(day, inSameDayAs: now) {
                    NowLine(width: width).offset(y: CalendarGrid.y(minute: nowMinute))
                }
            }
            .frame(width: width, height: CalendarGrid.dayHeight, alignment: .topLeading)
        }
        .frame(maxWidth: .infinity)
        .frame(height: CalendarGrid.dayHeight)
        .overlay(alignment: .leading) { GridLine(axis: .vertical) }
    }
}

/// The grid's measures and the pure arithmetic behind them, so they can be tested without a view.
enum CalendarGrid {
    static let hourHeight: CGFloat = 48
    static let dayHeight = hourHeight * 24
    /// The time axis: wide enough for "12:45 PM" in the caption size.
    static let timeWidth: CGFloat = 64
    /// Room above midnight so its label clears the all-day row.
    static let topInset: CGFloat = 10
    /// Half a caption line: hour labels sit centred on their line.
    static let labelCenter: CGFloat = 7
    /// The hour at the top of the grid when it appears: the working day from 8 AM is in view, with an hour of
    /// context above it.
    static let openingHour = 7
    /// The shortest event block, so a 5-minute event still has room for its title.
    static let minimumBlock: CGFloat = 20

    /// The seven days of `week`.
    static func days(of week: DateInterval, calendar: Calendar = .current) -> [Date] {
        (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: week.start) }
    }

    /// Minutes since midnight.
    static func minute(of date: Date, calendar: Calendar = .current) -> Int {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }

    /// The grid's vertical position for a minute of the day.
    static func y(minute: Int) -> CGFloat { CGFloat(minute) / 60 * hourHeight }

    /// An event block's height for its length, never shorter than `minimumBlock`.
    static func blockHeight(minutes: Int) -> CGFloat {
        max(minimumBlock, CGFloat(minutes) / 60 * hourHeight - Metrics.borderWidth * 2)
    }

    /// How many lines of title fit a block of `height`; a block of two lines or more also shows its start time.
    static func titleLines(height: CGFloat) -> Int { max(1, Int((height - Space.s1) / 14)) }

    /// An hour's label shows unless the current time's label sits on top of it.
    static func showsLabel(hour: Int, nowMinute: Int?) -> Bool {
        guard let nowMinute else { return true }
        return abs(hour * 60 - nowMinute) >= 15
    }

    static func overlaps(_ event: AgendaEvent, day: Date, calendar: Calendar = .current) -> Bool {
        guard let end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: day)) else { return false }
        return event.start < end && event.end > calendar.startOfDay(for: day)
    }

    static func allDay(_ events: [AgendaEvent], on day: Date, calendar: Calendar = .current) -> [AgendaEvent] {
        events.filter { $0.isAllDay && overlaps($0, day: day, calendar: calendar) }
    }

    static func timed(_ events: [AgendaEvent], on day: Date, calendar: Calendar = .current) -> [AgendaEvent] {
        events.filter { !$0.isAllDay && overlaps($0, day: day, calendar: calendar) }
    }
}

/// A connected overlap group shares its width; events within it take the first free lane.
struct CalendarWeekPlacement: Identifiable {
    let event: AgendaEvent
    let minute: Int
    let duration: Int
    let lane: Int
    let lanes: Int
    var id: String { event.id }
    private struct Slot {
        let event: AgendaEvent
        let start: Int
        let end: Int
        let lane: Int
    }

    static func place(_ events: [AgendaEvent], on day: Date, calendar: Calendar = .current) -> [Self] {
        guard let dayEnd = calendar.date(byAdding: .day, value: 1, to: day) else { return [] }
        let sorted = events.sorted { $0.start < $1.start }
        var result: [Self] = []
        var group: [Slot] = []
        var groupEnd = 0
        var active: [(end: Int, lane: Int)] = []
        func flush() {
            let count = (group.map(\.lane).max() ?? -1) + 1
            result += group.map {
                Self(
                    event: $0.event, minute: $0.start, duration: $0.end - $0.start,
                    lane: $0.lane, lanes: count)
            }
            group.removeAll(keepingCapacity: true)
            active.removeAll(keepingCapacity: true)
        }
        for event in sorted {
            let start = max(day, event.start)
            let end = min(dayEnd, event.end)
            guard end > start else { continue }
            let startComponents = calendar.dateComponents([.hour, .minute], from: start)
            let startMinute = (startComponents.hour ?? 0) * 60 + (startComponents.minute ?? 0)
            let endComponents = calendar.dateComponents([.hour, .minute], from: end)
            let endMinute = end == dayEnd ? 24 * 60 : (endComponents.hour ?? 0) * 60 + (endComponents.minute ?? 0)
            if startMinute >= groupEnd && !group.isEmpty { flush() }
            active.removeAll { $0.end <= startMinute }
            let used = Set(active.map(\.lane))
            var lane = 0
            while used.contains(lane) { lane += 1 }
            group.append(Slot(event: event, start: startMinute, end: endMinute, lane: lane))
            active.append((endMinute, lane))
            groupEnd = max(groupEnd, endMinute)
        }
        if !group.isEmpty { flush() }
        return result
    }
}

/// A day in the week's header: "Thu 26". Today's date sits in an accent circle, the selected day in a grey one.
private struct CalendarDayHeader: View {
    let day: Date
    let isToday: Bool
    let isSelected: Bool
    let select: () -> Void

    var body: some View {
        Button(action: select) {
            HStack(spacing: Space.s1) {
                Text(day, format: .dateTime.weekday(.abbreviated))
                    .textRole(.bodySmall, lineBox: false)
                    .foregroundStyle(isToday ? Theme.accentText : Theme.inkMuted)
                Text(day, format: .dateTime.day())
                    .textRole(.label, lineBox: false)
                    .fontWeight(isToday || isSelected ? .semibold : .regular)
                    .monospacedDigit()
                    .foregroundStyle(isToday ? Theme.inkOnAccent : Theme.ink)
                    .frame(minWidth: Metrics.controlSm, minHeight: Metrics.controlSm)
                    .padding(.horizontal, Space.sHalf)
                    .background {
                        if isToday {
                            Capsule().fill(Theme.accent)
                        } else if isSelected {
                            Capsule().fill(Theme.fillStrong)
                        }
                    }
            }
            .frame(maxWidth: .infinity, minHeight: Space.s8 + Space.s1)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(day.formatted(date: .complete, time: .omitted))
        .accessibilityValue(isToday ? "Today" : "")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .help("Show \(day.formatted(.dateTime.weekday(.wide).month(.wide).day()))")
    }
}

/// One event: tinted in its calendar's colour with a leading bar in the full colour, the title, and its start
/// time when the block has room for a second line.
private struct CalendarEventBlock: View {
    let event: AgendaEvent
    let lines: Int
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: event.title)
                .font(.system(size: TextRole.caption.size, weight: .semibold))
                .lineLimit(max(1, lines - (lines > 1 ? 1 : 0)))
            if lines > 1, !event.isAllDay {
                Text(verbatim: AgendaTime.start(of: event))
                    .textRole(.caption, lineBox: false)
                    .monospacedDigit()
                    .lineLimit(1)
            }
        }
        .foregroundStyle(Theme.ink)
        .padding(.leading, Metrics.ruleWidth + Space.s1)
        .padding(.trailing, Space.s1)
        .padding(.vertical, Space.sHalf)
        .frame(maxWidth: .infinity, maxHeight: lines == 1 && event.isAllDay ? nil : .infinity, alignment: .topLeading)
        .background(event.color.opacity(colorScheme == .dark ? 0.32 : 0.2))
        .overlay(alignment: .leading) { event.color.frame(width: Metrics.ruleWidth) }
        .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
        .contentShape(Rectangle())
        .help(AgendaTime.tooltip(event, editable: true))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(AgendaTime.spoken(event))
        .editsEvent(event)
    }
}

/// Every hour's hairline across one day.
private struct HourLines: View {
    var body: some View {
        Canvas { context, size in
            for hour in 0...24 {
                let rect = CGRect(x: 0, y: CalendarGrid.y(minute: hour * 60), width: size.width, height: 1)
                context.fill(Path(rect), with: .color(Theme.separator))
            }
        }
        .accessibilityHidden(true)
    }
}

/// A 1 pt grid rule.
private struct GridLine: View {
    let axis: Axis

    var body: some View {
        Rectangle()
            .fill(Theme.separator)
            .frame(width: axis == .vertical ? Metrics.borderWidth : nil)
            .frame(height: axis == .horizontal ? Metrics.borderWidth : nil)
            .accessibilityHidden(true)
    }
}

private struct GridWidthKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

extension View {
    /// Lays a row out at the hours' width (once measured), leading-aligned.
    fileprivate func alignedToGrid(_ width: CGFloat?) -> some View {
        frame(width: width).frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The current time across today's column: an accent line with a dot on the day's leading edge.
private struct NowLine: View {
    let width: CGFloat
    private static let dot: CGFloat = 7

    var body: some View {
        HStack(spacing: 0) {
            Circle().fill(Theme.accent).frame(width: Self.dot, height: Self.dot)
            Rectangle().fill(Theme.accent).frame(height: Metrics.markStroke)
        }
        .frame(width: width + Self.dot / 2)
        .offset(x: -Self.dot / 2, y: -Self.dot / 2)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
