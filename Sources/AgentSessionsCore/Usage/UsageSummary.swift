import Foundation

/// Totals for one group of usage rows. Cost is split by source so the UI never presents an estimate
/// as a reported figure, and tokens with no known price are counted instead of priced at $0.
public struct UsageTotals: Equatable, Codable, Sendable {
    public var tokens = TokenUsage()
    public var responses = 0
    public var reportedUSD = 0.0
    public var estimatedUSD = 0.0
    public var unpricedResponses = 0

    public init() {}

    public var knownUSD: Double { reportedUSD + estimatedUSD }

    mutating func add(_ record: UsageRecord) {
        tokens += record.usage
        responses += 1
        let cost = CostEstimator.cost(of: record)
        switch cost.source {
        case .agent: reportedUSD += cost.usd ?? 0
        case .estimated: estimatedUSD += cost.usd ?? 0
        case .unknown: unpricedResponses += 1
        }
    }
}

public struct UsageGroup: Equatable, Codable, Sendable {
    public var agent: AgentKind
    public var model: String
    public var totals: UsageTotals
}

public struct UsageDay: Equatable, Codable, Sendable {
    /// Local calendar day, "yyyy-MM-dd".
    public var day: String
    public var totals: UsageTotals
}

public struct UsageSummary: Equatable, Codable, Sendable {
    public var fromMs: Int64
    public var toMs: Int64
    public var totals: UsageTotals
    public var byAgent: [AgentKind: UsageTotals]
    public var byModel: [UsageGroup]
    public var byDay: [UsageDay]
    public var priceTableAsOf: String

    /// Groups rows by agent, by agent+model and by local day in `calendar`'s time zone.
    public static func build(
        _ records: [UsageRecord], fromMs: Int64, toMs: Int64, calendar: Calendar = .current
    ) -> UsageSummary {
        var totals = UsageTotals()
        var byAgent: [AgentKind: UsageTotals] = [:]
        var byModel: [String: UsageGroup] = [:]
        var byDay: [String: UsageTotals] = [:]
        let formatter = DayFormatter(calendar: calendar)
        for record in records {
            totals.add(record)
            byAgent[record.agent, default: UsageTotals()].add(record)
            let key = "\(record.agent.rawValue)\u{1F}\(record.model)"
            byModel[key, default: UsageGroup(agent: record.agent, model: record.model, totals: UsageTotals())]
                .totals.add(record)
            byDay[formatter.day(milliseconds: record.timestampMs), default: UsageTotals()].add(record)
        }
        return UsageSummary(
            fromMs: fromMs, toMs: toMs, totals: totals, byAgent: byAgent,
            byModel: byModel.values.sorted { $0.totals.tokens.total > $1.totals.tokens.total },
            byDay: byDay.map { UsageDay(day: $0.key, totals: $0.value) }.sorted { $0.day < $1.day },
            priceTableAsOf: PriceTable.asOf)
    }

    /// Start of the local day `daysBack` days before the one containing `now`.
    public static func startOfDay(daysBack: Int, now: Date = Date(), calendar: Calendar = .current) -> Int64 {
        let today = calendar.startOfDay(for: now)
        let start = calendar.date(byAdding: .day, value: -daysBack, to: today) ?? today
        return Int64(start.timeIntervalSince1970 * 1000)
    }
}

/// "yyyy-MM-dd" in a calendar's time zone without a DateFormatter per row.
struct DayFormatter {
    let calendar: Calendar

    func day(milliseconds: Int64) -> String {
        let parts = calendar.dateComponents(
            [.year, .month, .day], from: Date(timeIntervalSince1970: Double(milliseconds) / 1000))
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
}
