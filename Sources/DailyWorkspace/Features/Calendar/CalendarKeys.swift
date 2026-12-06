import Foundation

/// Superhuman-style keys on the Calendar screen: j or l next day, k or h previous day, n and p a week either way,
/// t today, c a new event. Nothing is written by a key except through the event editor, which asks first.
enum CalendarKey: Equatable {
    case move(days: Int)
    case today
    case newEvent

    static let characters = "jklhnptc"

    init?(_ characters: String) {
        switch characters {
        case "j", "l": self = .move(days: 1)
        case "k", "h": self = .move(days: -1)
        case "n": self = .move(days: 7)
        case "p": self = .move(days: -7)
        case "t": self = .today
        case "c": self = .newEvent
        default: return nil
        }
    }
}
