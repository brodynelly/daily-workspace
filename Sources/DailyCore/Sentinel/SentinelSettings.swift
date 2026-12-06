import Foundation

/// The Sentinel's limits, saved as `sentinel` in `settings.json` and edited in Settings → AI → Sentinel. Only a
/// person changes them: no Assistant tool writes settings (ADR 0107: agents never write their own limits). A missing
/// or mistyped key keeps its default and every number is clamped.
public struct SentinelSettings: Codable, Equatable, Sendable {
    /// Run sweeps while the app is open and the Assistant is on.
    public var enabled: Bool
    /// Minutes between clock sweeps.
    public var sweepMinutes: Int
    /// Minutes after midnight at which the question digest goes out (ADR 0107's `question_digest`). Default 08:00
    /// and 16:00, "twice a day".
    public var digestTimes: [Int]
    /// Quiet hours, minutes after midnight; nothing is delivered from `quietStart` up to `quietEnd`. A range that
    /// crosses midnight (20:00 to 08:00, the default) is allowed; equal values mean no quiet hours.
    public var quietStart: Int
    public var quietEnd: Int
    /// Minutes after midnight for the daily deep hunt (runs once a day, before the first digest by default).
    public var huntTime: Int
    /// Most model tokens (input plus output) the Sentinel may use in one local day. Detectors still run past it.
    public var dailyTokenCap: Int

    public static let sweepRange = 10...240
    public static let tokenCapRange = 10_000...5_000_000
    public static let minutesInDay = 1_440

    public init(
        enabled: Bool = true, sweepMinutes: Int = 30, digestTimes: [Int] = [8 * 60, 16 * 60],
        quietStart: Int = 20 * 60, quietEnd: Int = 8 * 60, huntTime: Int = 7 * 60 + 30,
        dailyTokenCap: Int = 400_000
    ) {
        self.enabled = enabled
        self.sweepMinutes = sweepMinutes
        self.digestTimes = digestTimes
        self.quietStart = quietStart
        self.quietEnd = quietEnd
        self.huntTime = huntTime
        self.dailyTokenCap = dailyTokenCap
        self = validated
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let fallback = SentinelSettings()
        func value<T: Decodable>(_ type: T.Type, _ key: CodingKeys, _ defaultValue: T) -> T {
            (try? c.decodeIfPresent(type, forKey: key)) ?? defaultValue
        }
        self.init(
            enabled: value(Bool.self, .enabled, fallback.enabled),
            sweepMinutes: value(Int.self, .sweepMinutes, fallback.sweepMinutes),
            digestTimes: value([Int].self, .digestTimes, fallback.digestTimes),
            quietStart: value(Int.self, .quietStart, fallback.quietStart),
            quietEnd: value(Int.self, .quietEnd, fallback.quietEnd),
            huntTime: value(Int.self, .huntTime, fallback.huntTime),
            dailyTokenCap: value(Int.self, .dailyTokenCap, fallback.dailyTokenCap))
    }

    /// Numbers in range, digest times sorted without repeats (at most 6).
    public var validated: SentinelSettings {
        var copy = self
        let day = 0...(Self.minutesInDay - 1)
        copy.sweepMinutes = Self.clamp(sweepMinutes, Self.sweepRange)
        copy.digestTimes = Array(Set(digestTimes.map { Self.clamp($0, day) })).sorted().prefix(6).map { $0 }
        copy.quietStart = Self.clamp(quietStart, day)
        copy.quietEnd = Self.clamp(quietEnd, day)
        copy.huntTime = Self.clamp(huntTime, day)
        copy.dailyTokenCap = Self.clamp(dailyTokenCap, Self.tokenCapRange)
        return copy
    }

    /// True inside quiet hours at `date`.
    public func isQuiet(at date: Date, calendar: Calendar) -> Bool {
        guard quietStart != quietEnd else { return false }
        let minute = Self.minuteOfDay(date, calendar: calendar)
        return quietStart < quietEnd
            ? (quietStart..<quietEnd).contains(minute)
            : minute >= quietStart || minute < quietEnd
    }

    /// The latest digest moment at or before `date` that comes after `lastDigest` and is outside quiet hours, or
    /// nil when none is due. Missed moments collapse into one.
    public func dueDigest(lastDigest: Date?, now date: Date, calendar: Calendar) -> Date? {
        guard !isQuiet(at: date, calendar: calendar) else { return nil }
        let moments = digestTimes.compactMap { Self.moment($0, on: date, calendar: calendar) }
            .filter { $0 <= date && !isQuiet(at: $0, calendar: calendar) }
        guard let latest = moments.max() else { return nil }
        if let lastDigest, lastDigest >= latest { return nil }
        return latest
    }

    /// Today's hunt moment if it has passed and no hunt ran since it.
    public func dueHunt(lastHunt: Date?, now date: Date, calendar: Calendar) -> Date? {
        guard
            let moment = Self.moment(huntTime, on: date, calendar: calendar),
            moment <= date
        else { return nil }
        if let lastHunt, lastHunt >= moment { return nil }
        return moment
    }

    public static func minuteOfDay(_ date: Date, calendar: Calendar) -> Int {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }

    /// The wall-clock time `minute` (minutes after midnight) on `date`'s day, so a daylight-saving change does not move
    /// it. A time the clocks skip resolves to the next valid time.
    static func moment(_ minute: Int, on date: Date, calendar: Calendar) -> Date? {
        calendar.date(
            bySettingHour: minute / 60, minute: minute % 60, second: 0, of: date,
            matchingPolicy: .nextTime, repeatedTimePolicy: .first, direction: .forward)
    }

    private static func clamp(_ value: Int, _ range: ClosedRange<Int>) -> Int {
        min(max(value, range.lowerBound), range.upperBound)
    }
}
