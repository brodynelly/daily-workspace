import Foundation

/// One way to write a due date on a row, on every screen: "Due Nov 24" this year, "Due Nov 24, 2027" in any other.
/// The words that say it is today or overdue follow it on the row, in their tone with its mark.
enum DueDateText {
    static func label(due: Date, today: Date, calendar: Calendar) -> String {
        var style = Date.FormatStyle.dateTime.month(.abbreviated).day()
        if calendar.component(.year, from: due) != calendar.component(.year, from: today) {
            style = style.year()
        }
        style.calendar = calendar
        style.timeZone = calendar.timeZone
        style.locale = calendar.locale ?? .autoupdatingCurrent
        return "Due \(due.formatted(style))"
    }
}
