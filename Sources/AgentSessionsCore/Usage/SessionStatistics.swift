import Foundation

/// Cost split by token class. Only list-price estimates can be split; a cost the agent recorded
/// itself (Pi, omp, OpenCode) stays whole in `reportedUnsplit`.
public struct ClassCosts: Equatable, Codable, Sendable {
    public var input = 0.0
    public var cacheRead = 0.0
    public var cacheWrite = 0.0
    public var output = 0.0
    public var reportedUnsplit = 0.0

    public init() {}

    public var total: Double { input + cacheRead + cacheWrite + output + reportedUnsplit }
}

/// Usage of one model, or of one thread (the main conversation or a sub-agent).
public struct StatisticsGroup: Equatable, Codable, Sendable {
    public var label: String
    public var totals: UsageTotals
    public var lastMs: Int64
}

public struct TimelineBucket: Equatable, Codable, Sendable {
    public var startMs: Int64
    public var tokens: Int64
    public var output: Int64
    public var responses: Int
}

/// Everything the session board shows, computed from the session's usage rows. Pure, so it is
/// tested without a store.
public struct SessionStatistics: Equatable, Codable, Sendable {
    /// Gaps longer than this between responses are idle time, not work.
    public static let idleGapMs: Int64 = 5 * 60_000

    public var totals = UsageTotals()
    public var costs = ClassCosts()
    public var byModel: [StatisticsGroup] = []
    public var byThread: [StatisticsGroup] = []
    public var timeline: [TimelineBucket] = []
    public var bucketMs: Int64 = 60_000
    public var firstMs: Int64?
    public var lastMs: Int64?
    /// Time spent working: the sum of gaps between responses no longer than `idleGapMs`.
    public var activeMs: Int64 = 0
    /// The newest main-thread request's prompt (input plus cache): how full the context is now.
    public var latestPromptTokens: Int64?
    public var peakPromptTokens: Int64 = 0
    public var contextWindow: Int64?
    public var largestResponseTokens: Int64 = 0

    public init() {}

    public var promptTokens: Int64 { totals.tokens.promptTokens }

    /// Share of prompt tokens served from cache.
    public var cacheHitRate: Double? {
        promptTokens > 0 ? Double(totals.tokens.cacheRead) / Double(promptTokens) : nil
    }

    public var contextFraction: Double? {
        guard let window = contextWindow, window > 0, let latest = latestPromptTokens else { return nil }
        return Double(latest) / Double(window)
    }

    public var averageTokensPerResponse: Double? {
        totals.responses > 0 ? Double(totals.tokens.total) / Double(totals.responses) : nil
    }

    public var outputPerActiveMinute: Double? {
        activeMs >= 60_000 ? Double(totals.tokens.output) / (Double(activeMs) / 60_000) : nil
    }

    public var costPerActiveHour: Double? {
        activeMs >= 60_000 ? totals.knownUSD / (Double(activeMs) / 3_600_000) : nil
    }

    public var wallMs: Int64 {
        guard let firstMs, let lastMs else { return 0 }
        return lastMs - firstMs
    }

    public static func build(
        _ records: [UsageRecord], contextWindow: Int64?, model: String?, buckets: Int = 48
    ) -> SessionStatistics {
        let sorted = records.sorted { $0.timestampMs < $1.timestampMs }
        var statistics = SessionStatistics()
        var models: [String: StatisticsGroup] = [:]
        var threads: [String: StatisticsGroup] = [:]
        var previous: Int64?
        for record in sorted {
            statistics.totals.add(record)
            statistics.costs.add(record)
            add(record, as: record.model, to: &models)
            add(record, as: threadLabel(record), to: &threads)
            if let previous, record.timestampMs - previous <= idleGapMs {
                statistics.activeMs += record.timestampMs - previous
            }
            previous = record.timestampMs
            statistics.largestResponseTokens = max(statistics.largestResponseTokens, record.usage.total)
            if !record.isSidechain {
                statistics.latestPromptTokens = record.usage.promptTokens
                statistics.peakPromptTokens = max(statistics.peakPromptTokens, record.usage.promptTokens)
            }
        }
        statistics.firstMs = sorted.first?.timestampMs
        statistics.lastMs = sorted.last?.timestampMs
        statistics.byModel = models.values.sorted { $0.totals.tokens.total > $1.totals.tokens.total }
        statistics.byThread = threads.values.sorted { lhs, rhs in
            lhs.label == "main" || (rhs.label != "main" && lhs.totals.tokens.total > rhs.totals.tokens.total)
        }
        statistics.contextWindow =
            contextWindow ?? (model ?? sorted.last(where: { !$0.isSidechain })?.model).flatMap(ContextWindows.tokens)
        statistics.fillTimeline(sorted, buckets: buckets)
        return statistics
    }

    static func threadLabel(_ record: UsageRecord) -> String {
        record.isSidechain ? (record.subagentID ?? "sub-agent") : "main"
    }

    private static func add(_ record: UsageRecord, as label: String, to groups: inout [String: StatisticsGroup]) {
        var group = groups[label] ?? StatisticsGroup(label: label, totals: UsageTotals(), lastMs: 0)
        group.totals.add(record)
        group.lastMs = max(group.lastMs, record.timestampMs)
        groups[label] = group
    }

    /// Equal-width buckets from the first response to the last, at least a minute wide.
    private mutating func fillTimeline(_ sorted: [UsageRecord], buckets: Int) {
        guard let first = sorted.first?.timestampMs, let last = sorted.last?.timestampMs, buckets > 0 else { return }
        let span = max(1, last - first)
        bucketMs = max(60_000, (span + Int64(buckets) - 1) / Int64(buckets))
        let count = Int(min(Int64(buckets), span / bucketMs + 1))
        timeline = (0..<count).map {
            TimelineBucket(startMs: first + Int64($0) * bucketMs, tokens: 0, output: 0, responses: 0)
        }
        for record in sorted {
            let index = min(count - 1, Int((record.timestampMs - first) / bucketMs))
            timeline[index].tokens += record.usage.total
            timeline[index].output += record.usage.output
            timeline[index].responses += 1
        }
    }
}

extension ClassCosts {
    mutating func add(_ record: UsageRecord) {
        if let reported = record.reportedCostUSD, reported.isFinite, reported >= 0 {
            reportedUnsplit += reported
            return
        }
        guard let rates = PriceTable.price(for: record.model)?.rates(for: record.usage, speed: record.speed) else {
            return
        }
        let usage = record.usage
        input += Double(usage.input) * rates.input / 1_000_000
        cacheRead += Double(usage.cacheRead) * rates.cacheRead / 1_000_000
        cacheWrite +=
            (Double(usage.cacheWriteShort) * rates.cacheWriteShort + Double(usage.cacheWriteLong) * rates.cacheWriteLong)
            / 1_000_000
        output += Double(usage.output) * rates.output / 1_000_000
    }
}

/// Published context windows, used when the agent doesn't record its own (Codex does).
public enum ContextWindows {
    static let claude: [String: Int64] = [
        "claude-fable-5-2": 1_000_000, "claude-fable-5-1": 1_000_000, "claude-fable-5": 1_000_000,
        "claude-opus-5-5": 1_000_000, "claude-opus-5": 1_000_000, "claude-opus-4-8": 1_000_000,
        "claude-opus-4-7": 1_000_000, "claude-opus-4-6": 1_000_000, "claude-sonnet-5-5": 1_000_000,
        "claude-sonnet-5": 1_000_000, "claude-sonnet-4-6": 1_000_000, "claude-haiku-5-5": 1_000_000,
        "claude-haiku-4-5": 200_000,
    ]

    public static func tokens(for model: String) -> Int64? {
        var name = model.lowercased()
        if let slash = name.lastIndex(of: "/") { name = String(name[name.index(after: slash)...]) }
        if let window = claude[name] { return window }
        if let dash = name.lastIndex(of: "-"), name[name.index(after: dash)...].count == 8 {
            return claude[String(name[..<dash])]
        }
        return nil
    }
}
