import DailyCore
import Foundation
import OSLog

/// Unified-log channels. Stream them with `scripts/build_and_run.sh --app-logs`, or open Help › Debug Log (⌥⌘L).
/// Never log note text, chat content or credentials; mark paths `.private`. Error descriptions can embed
/// file names, so log them via `Log.code(_:)` (public) plus a `.private(mask: .hash)` description.
enum Log {
    static let subsystem = "app.dailyworkspace.mac"

    /// Every line logged through these channels, redacted, for the Debug Log window (the last 5,000).
    static let buffer = DebugLogBuffer()

    static let app = AppLogger(category: "app")
    static let vault = AppLogger(category: "vault")
    static let notes = AppLogger(category: "notes")
    static let tasks = AppLogger(category: "tasks")
    static let capture = AppLogger(category: "capture")
    static let calendar = AppLogger(category: "calendar")
    static let reminders = AppLogger(category: "reminders")
    static let assistant = AppLogger(category: "assistant")
    static let luuna = AppLogger(category: "luuna")
    /// Agent session attention: counts and decisions only, never titles or paths.
    static let agents = AppLogger(category: "agents")

    /// Stable, path-free identity of an error, e.g. "NSCocoaErrorDomain#260".
    static func code(_ error: Error) -> String {
        let ns = error as NSError
        return "\(ns.domain)#\(ns.code)"
    }
}

/// A `Logger` that also keeps each line in `Log.buffer`. Messages use the same privacy labels as `Logger`; a
/// private value (any string without `privacy: .public`) is replaced by `<private>` before the line exists, so
/// it reaches neither the system log nor the Debug Log. Numbers and booleans are public, as in `Logger`.
struct AppLogger: Sendable {
    let category: String
    private let logger: Logger

    init(category: String) {
        self.category = category
        logger = Logger(subsystem: Log.subsystem, category: category)
    }

    func debug(_ message: LogMessage) { record(.debug, message) }
    func info(_ message: LogMessage) { record(.info, message) }
    func notice(_ message: LogMessage) { record(.notice, message) }
    func error(_ message: LogMessage) { record(.error, message) }
    func fault(_ message: LogMessage) { record(.fault, message) }

    private func record(_ level: DebugLogEntry.Level, _ message: LogMessage) {
        let entry = Log.buffer.append(date: Date(), level: level, category: category, message: message.text)
        let type: OSLogType
        switch level {
        case .debug: type = .debug
        case .info: type = .info
        case .notice: type = .default
        case .error: type = .error
        case .fault: type = .fault
        }
        logger.log(level: type, "\(entry.message, privacy: .public)")
    }
}

/// How an interpolated value may appear in a log line, as in `OSLogPrivacy`.
struct LogPrivacy: Sendable {
    fileprivate let isPublic: Bool

    static let `public` = LogPrivacy(isPublic: true)
    static let `private` = LogPrivacy(isPublic: false)
    static func `private`(mask: LogMask) -> LogPrivacy { LogPrivacy(isPublic: false) }
}

/// `Logger`'s mask option. A masked value is shown as `<private>` like any private one.
enum LogMask: Sendable {
    case hash
}

/// A log line with its private values already removed.
struct LogMessage: ExpressibleByStringInterpolation, Sendable {
    let text: String

    init(stringLiteral value: String) { text = value }
    init(stringInterpolation: Interpolation) { text = stringInterpolation.text }

    struct Interpolation: StringInterpolationProtocol {
        fileprivate var text = ""

        init(literalCapacity: Int, interpolationCount: Int) { text.reserveCapacity(literalCapacity) }

        mutating func appendLiteral(_ literal: String) { text += literal }

        mutating func appendInterpolation(_ value: some CustomStringConvertible, privacy: LogPrivacy = .private) {
            text += privacy.isPublic ? value.description : "<private>"
        }

        mutating func appendInterpolation(_ value: some BinaryInteger, privacy: LogPrivacy = .public) {
            text += privacy.isPublic ? String(value) : "<private>"
        }

        mutating func appendInterpolation(
            _ value: some BinaryFloatingPoint & CustomStringConvertible,
            privacy: LogPrivacy = .public
        ) {
            text += privacy.isPublic ? value.description : "<private>"
        }

        mutating func appendInterpolation(_ value: Bool, privacy: LogPrivacy = .public) {
            text += privacy.isPublic ? String(value) : "<private>"
        }
    }
}
