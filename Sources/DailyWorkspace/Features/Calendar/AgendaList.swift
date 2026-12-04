import SwiftUI

/// How an event's time reads in lists, tooltips and VoiceOver. Pure, so it can be tested without a view.
enum AgendaTime {
    /// "All day", or the start in the system's short time style ("9:30 AM").
    static func start(of event: AgendaEvent) -> String {
        event.isAllDay ? "All day" : event.start.formatted(date: .omitted, time: .shortened)
    }

    /// The end in the short time style; nil for an all-day event.
    static func end(of event: AgendaEvent) -> String? {
        event.isAllDay ? nil : event.end.formatted(date: .omitted, time: .shortened)
    }

    /// "9:30 AM – 9:45 AM", or "All day".
    static func range(of event: AgendaEvent) -> String {
        guard let end = end(of: event) else { return start(of: event) }
        return "\(start(of: event)) – \(end)"
    }

    /// What VoiceOver reads for one event: "Standup, 9:30 AM to 9:45 AM, Zoom, Work calendar".
    static func spoken(_ event: AgendaEvent) -> String {
        let time = end(of: event).map { "\(start(of: event)) to \($0)" } ?? start(of: event)
        let location = event.location.flatMap { $0.isEmpty ? nil : $0 }
        return [event.title, time, location, "\(event.calendarTitle) calendar"].compactMap { $0 }
            .joined(separator: ", ")
    }

    /// The tooltip of an event block or row: the whole title, the time and the calendar.
    static func tooltip(_ event: AgendaEvent, editable: Bool) -> String {
        let lines = [event.title, "\(range(of: event)) · \(event.calendarTitle)"]
        return (lines + (editable ? ["Double-click or press Return to edit"] : [])).joined(separator: "\n")
    }
}

/// One event in a day's list: the start and end in a column of tabular numerals, the calendar's colour as a bar,
/// the title with its location, and the calendar's name. `rail` is the narrow form for the Calendar month rail:
/// the title over its time. With `editable`, it takes keyboard focus, and double-click, Return, the context menu or
/// the accessibility action edits it.
struct AgendaEventRow: View {
    enum Style { case list, rail }

    let event: AgendaEvent
    var style = Style.list
    var editable = true
    /// Where the event sits against the clock (Today's agenda only): a past event is drawn quieter, the current
    /// one says "Now" and the next one says how soon it starts.
    var timing: AgendaTiming?

    private var isPast: Bool { timing == .past }
    /// The title's and start time's ink: quieter once the event is over.
    private var primaryInk: Color { isPast ? Theme.inkMuted : Theme.ink }

    /// Wide enough for "12:00 PM" in the small body size.
    private static let timeColumn: CGFloat = 60

    var body: some View {
        Group {
            switch style {
            case .list: listRow
            case .rail: railRow
            }
        }
        .padding(.vertical, style == .list ? Space.s2 : Space.s1Half)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .help(AgendaTime.tooltip(event, editable: editable))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(AgendaTime.spoken(event) + (timing.map { ", \($0.spoken)" } ?? ""))
        .editsEvent(event, enabled: editable)
    }

    private var listRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.s3) {
            VStack(alignment: .trailing, spacing: Space.sHalf) {
                Text(verbatim: AgendaTime.start(of: event))
                    .textRole(.bodySmall, lineBox: false)
                    .foregroundStyle(primaryInk)
                if let end = AgendaTime.end(of: event) {
                    Text(verbatim: end)
                        .textRole(.caption, lineBox: false)
                        .foregroundStyle(Theme.inkMuted)
                }
            }
            .monospacedDigit()
            .frame(width: Self.timeColumn, alignment: .trailing)
            titleBlock(title: .body, detail: AgendaTime.location(of: event))
            Text(verbatim: event.calendarTitle)
                .textRole(.caption, lineBox: false)
                .foregroundStyle(Theme.inkMuted)
                .lineLimit(1)
                .fixedSize()
        }
    }

    private var railRow: some View {
        titleBlock(title: .bodySmall, detail: AgendaTime.range(of: event), monospacedDetail: true)
    }

    /// The title and one detail line, inset from the calendar's colour bar.
    private func titleBlock(title role: TextRole, detail: String?, monospacedDetail: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: Space.sHalf) {
            Text(verbatim: event.title)
                .textRole(role, lineBox: false)
                .foregroundStyle(primaryInk)
                .fixedSize(horizontal: false, vertical: true)
            if let detail {
                Text(verbatim: detail)
                    .textRole(.caption, lineBox: false)
                    .foregroundStyle(Theme.inkMuted)
                    .monospacedDigit()
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let timing, let label = timing.label { AgendaTimingLabel(timing: timing, label: label) }
        }
        .padding(.leading, Metrics.ruleWidth + Space.s2)
        .frame(maxWidth: .infinity, alignment: .leading)
        // A past event's bar keeps its calendar's colour at half strength, so the calendar stays recognisable.
        .overlay(alignment: .leading) { CalendarColorBar(color: event.color).opacity(isPast ? 0.5 : 1) }
    }
}

extension AgendaTime {
    /// The event's location when it has one.
    static func location(of event: AgendaEvent) -> String? {
        guard let location = event.location, !location.isEmpty else { return nil }
        return location
    }
}

/// "Now" with a filled dot in the accent (as the Calendar grid's current-time line), or "Next · in 25 min" in the
/// body ink. The words carry the meaning; the dot only marks it. Read by the row's accessibility label.
private struct AgendaTimingLabel: View {
    let timing: AgendaTiming
    let label: String

    var body: some View {
        HStack(spacing: Space.s1) {
            if timing == .now {
                Circle()
                    .fill(Theme.accentText)
                    .frame(width: Space.s1Half, height: Space.s1Half)
            }
            Text(verbatim: label)
                .textRole(.caption, lineBox: false)
                .fontWeight(.semibold)
                .monospacedDigit()
        }
        .foregroundStyle(timing == .now ? Theme.accentText : Theme.inkBody)
        .padding(.top, Space.sHalf)
        .accessibilityHidden(true)
    }
}

/// The calendar's own colour as a 3 pt rounded bar: the calendar's identity, never a status.
struct CalendarColorBar: View {
    let color: Color

    var body: some View {
        RoundedRectangle(cornerRadius: Metrics.ruleWidth / 2, style: .continuous)
            .fill(color)
            .frame(width: Metrics.ruleWidth)
            .accessibilityHidden(true)
    }
}

extension View {
    /// Double-click, Return or Space while it has keyboard focus, the context menu's "Edit event…" or the
    /// accessibility action opens the event editor sheet. The event takes keyboard focus as a control does (Tab
    /// with keyboard navigation or Full Keyboard Access on) and then shows the focus ring. Does nothing when
    /// `enabled` is false.
    func editsEvent(_ event: AgendaEvent, enabled: Bool = true) -> some View {
        modifier(EventEditing(event: event, enabled: enabled))
    }
}

private struct EventEditing: ViewModifier {
    let event: AgendaEvent
    let enabled: Bool
    @State private var editing = false
    @FocusState private var focused: Bool

    func body(content: Content) -> some View {
        if enabled {
            content
                // Focusable as a control is (Tab with keyboard navigation on), so it never takes the window's
                // first focus on its own.
                .focusable(interactions: .activate)
                .focused($focused)
                .focusEffectDisabled()
                .overlay {
                    // The system focus ring follows the view's frame; this one follows the block's corners.
                    if focused {
                        RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                            .strokeBorder(Theme.focusRing, lineWidth: Metrics.markStroke)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                .onKeyPress(keys: [.return, .space]) { _ in
                    editing = true
                    return .handled
                }
                .onTapGesture(count: 2) { editing = true }
                .contextMenu { Button("Edit event…") { editing = true } }
                .accessibilityAction(named: "Edit event") { editing = true }
                .sheet(isPresented: $editing) { EventEditorView(event: event) }
        } else {
            content
        }
    }
}
