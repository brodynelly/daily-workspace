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
    /// While Calendar cannot be read: the hours and the all-day row are drawn faint (less faint with Increase
    /// Contrast); the days of the week stay legible, since they need no access.
    var dimmed = false
    let select: (Date) -> Void

    @Environment(\.colorSchemeContrast) private var contrast
    @State private var now = Date()
    /// The hours' width inside the scroll view, which a legacy scroll bar narrows; the header and the all-day row
    /// take the same width so their columns line up with the hours'.
    @State private var gridWidth: CGFloat?
    /// The hours' visible height, which decides where the grid opens.
    @State private var viewportHeight: CGFloat = 0
    /// Whether the grid has made its opening scroll since it appeared.
    @State private var opened = false

    private var days: [Date] { CalendarGrid.days(of: week) }
    private var nowMinute: Int? {
        CalendarGrid.week(week, holds: now) ? CalendarGrid.minute(of: now) : nil
    }

    var body: some View {
        VStack(spacing: 0) {
            header.alignedToGrid(gridWidth)
            Hairline()
            allDayRow.alignedToGrid(gridWidth).opacity(gridOpacity)
            Hairline()
            hours.opacity(gridOpacity)
        }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                now = Date()
            }
        }
    }

    private var gridOpacity: Double {
        guard dimmed else { return 1 }
        return contrast == .increased ? 0.7 : 0.45
    }

    /// The scrolling hours, opened where the working morning or the current time can be seen.
    private var hours: some View {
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
            .background {
                GeometryReader { Color.clear.preference(key: ViewportHeightKey.self, value: $0.size.height) }
            }
            .onPreferenceChange(GridWidthKey.self) { width in
                gridWidth = width > 0 ? width : nil
            }
            .onPreferenceChange(ViewportHeightKey.self) { height in
                viewportHeight = height
                // Open once the viewport has a height: the target depends on how many hours it shows.
                guard !opened, height > 0 else { return }
                opened = true
                scrollToOpening(proxy, nowMinute: nowMinute)
            }
            .onChange(of: week) { _, shown in
                // Another week opens at the working morning; back on the week that holds today, show the current
                // time again.
                let current = Date()
                let holdsToday = CalendarGrid.week(shown, holds: current)
                scrollToOpening(proxy, nowMinute: holdsToday ? CalendarGrid.minute(of: current) : nil)
            }
        }
    }

    /// Opens on the working morning, or on the current time while this week holds today and the time would
    /// otherwise sit above or below the visible hours. After the first layout, or the scroll view has no content
    /// height to scroll in yet.
    private func scrollToOpening(_ proxy: ScrollViewProxy, nowMinute: Int?) {
        let target = CalendarGrid.openingTarget(
            nowMinute: nowMinute, visibleHours: Double(viewportHeight / CalendarGrid.hourHeight))
        DispatchQueue.main.async { proxy.scrollTo(target.hour, anchor: target.anchor) }
    }

    // MARK: Header and all-day row

    private var header: some View {
        HStack(spacing: 0) {
            Color.clear.frame(width: CalendarGrid.timeWidth, height: 0)
            ForEach(days, id: \.self) { day in
                CalendarDayHeader(
                    day: day, isToday: Calendar.current.isDate(day, inSameDayAs: now),
                    isSelected: Calendar.current.isDate(day, inSameDayAs: selectedDay), selectable: !dimmed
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

/// A day in the week's header: "Thu 26". Today's date sits in an accent circle, the selected day in a grey one.
/// While the week is dimmed (Calendar not connected) the days are drawn the same but are not a control, so they stay
/// legible instead of drawing as a disabled button.
private struct CalendarDayHeader: View {
    let day: Date
    let isToday: Bool
    let isSelected: Bool
    var selectable = true
    let select: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false

    var body: some View {
        if selectable {
            Button(action: select) { label }
                .buttonStyle(.plain)
                .onHover { hovered = $0 }
                .animation(Motion.stateChange(reduceMotion: reduceMotion), value: hovered)
                .accessibilityLabel(day.formatted(date: .complete, time: .omitted))
                .accessibilityValue(isToday ? "Today" : "")
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .help("Show \(day.formatted(.dateTime.weekday(.wide).month(.wide).day()))")
        } else {
            label
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(day.formatted(date: .complete, time: .omitted))
                .accessibilityValue(isToday ? "Today" : "")
        }
    }

    private var label: some View {
        HStack(spacing: Space.s1) {
            Text(day, format: .dateTime.weekday(.abbreviated))
                .textRole(.bodySmall, lineBox: false)
                .foregroundStyle(isToday ? Theme.accentText : Theme.inkMuted)
            Text(day, format: .dateTime.day())
                .textRole(.label, lineBox: false)
                .fontWeight(isToday || isSelected ? .semibold : .regular)
                .monospacedDigit()
                .foregroundStyle(dayForeground)
                .frame(minWidth: Metrics.controlSm, minHeight: Metrics.controlSm)
                .padding(.horizontal, Space.sHalf)
                .background {
                    if let fill = dayBackground {
                        Capsule().fill(fill)
                    }
                }
        }
        .frame(maxWidth: .infinity, minHeight: Space.s8 + Space.s1)
        .contentShape(Rectangle())
    }

    private var dayForeground: Color {
        if isToday { return Theme.inkOnAccent }
        if isSelected { return Theme.inkOnHighlight }
        return Theme.ink
    }

    private var dayBackground: Color? {
        if isToday { return Theme.accent }
        if isSelected { return Theme.highlight }
        return (hovered && selectable) ? Theme.softFill : nil
    }
}

/// One event: lightly tinted in its calendar's colour with a leading bar in the full colour, the title, and its start
/// time when the block has room for a second line.
private struct CalendarEventBlock: View {
    let event: AgendaEvent
    let lines: Int
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: event.title)
                .textRole(.caption, lineBox: false)
                .fontWeight(.semibold)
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
        .background(event.color.opacity(tintOpacity))
        .overlay(alignment: .leading) { event.color.frame(width: Metrics.ruleWidth) }
        .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        .animation(Motion.stateChange(reduceMotion: reduceMotion), value: hovered)
        .help(AgendaTime.tooltip(event, editable: true))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(AgendaTime.spoken(event))
        .editsEvent(event)
    }

    private var tintOpacity: Double {
        if colorScheme == .dark { return hovered ? 0.28 : 0.20 }
        return hovered ? 0.18 : 0.12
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

private struct ViewportHeightKey: PreferenceKey {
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
