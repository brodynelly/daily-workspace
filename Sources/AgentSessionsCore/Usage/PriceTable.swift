import Foundation

/// USD per million tokens for each token class.
public struct TokenRates: Equatable, Sendable {
    public var input: Double
    public var output: Double
    public var cacheRead: Double
    public var cacheWriteShort: Double
    public var cacheWriteLong: Double

    public init(input: Double, output: Double, cacheRead: Double, cacheWriteShort: Double, cacheWriteLong: Double) {
        self.input = input
        self.output = output
        self.cacheRead = cacheRead
        self.cacheWriteShort = cacheWriteShort
        self.cacheWriteLong = cacheWriteLong
    }

    func cost(_ usage: TokenUsage) -> Double {
        (Double(usage.input) * input + Double(usage.output) * output + Double(usage.cacheRead) * cacheRead
            + Double(usage.cacheWriteShort) * cacheWriteShort + Double(usage.cacheWriteLong) * cacheWriteLong)
            / 1_000_000
    }

    func scaled(_ factor: Double) -> TokenRates {
        TokenRates(
            input: input * factor, output: output * factor, cacheRead: cacheRead * factor,
            cacheWriteShort: cacheWriteShort * factor, cacheWriteLong: cacheWriteLong * factor)
    }
}

public struct ModelPrice: Equatable, Sendable {
    public var standard: TokenRates
    /// Prompts above this many tokens (input + cache) bill at `longContext`.
    public var longContextThreshold: Int64?
    public var longContext: TokenRates?
    /// Rates for `speed == "fast"`; nil means unknown, so fast requests get no estimate.
    public var fast: TokenRates?

    func rates(for usage: TokenUsage, speed: String?) -> TokenRates? {
        if speed == "fast" { return fast }
        if let threshold = longContextThreshold, let longContext, usage.promptTokens > threshold { return longContext }
        return standard
    }
}

/// API list prices used to estimate cost for agents that record none (Claude Code, Codex). Subscription
/// plans are not billed this way, so these figures are "API-equivalent" estimates, labelled as such.
///
/// Sources, read 2026-11-26:
/// - Anthropic: platform.claude.com/docs/en/about-claude/pricing (cache writes 1.25x 5m / 2x 1h; cache-read
///   multiples differ by model; Haiku 5.5 has a second rate card above 100K prompt tokens; fast mode 2x)
/// - OpenAI: developers.openai.com/api/docs/pricing (short context up to 272K input tokens; cache writes
///   30m / 12h)
public enum PriceTable {
    public static let asOf = "2026-11-26"
    public static let sources = [
        "https://platform.claude.com/docs/en/about-claude/pricing",
        "https://developers.openai.com/api/docs/pricing",
    ]

    static func anthropic(_ input: Double, _ output: Double, cacheRead: Double, fastFactor: Double? = nil)
        -> ModelPrice
    {
        let rates = TokenRates(
            input: input, output: output, cacheRead: cacheRead, cacheWriteShort: input * 1.25,
            cacheWriteLong: input * 2)
        return ModelPrice(standard: rates, fast: fastFactor.map { rates.scaled($0) })
    }

    /// One OpenAI rate card: input, cached input, output, and the [30m, 12h] cache-write rates when listed
    /// (otherwise writes bill at the input rate).
    static func card(_ input: Double, _ cached: Double, _ output: Double, writes: [Double]? = nil) -> TokenRates {
        TokenRates(
            input: input, output: output, cacheRead: cached, cacheWriteShort: writes?.first ?? input,
            cacheWriteLong: writes?.last ?? input)
    }

    /// OpenAI bills prompts over 272K input tokens at the long-context card.
    static func openAI(_ standard: TokenRates, long: TokenRates) -> ModelPrice {
        ModelPrice(standard: standard, longContextThreshold: 272_000, longContext: long, fast: nil)
    }

    public static let models: [String: ModelPrice] = {
        var table: [String: ModelPrice] = [
            "claude-fable-5-2": anthropic(8, 40, cacheRead: 0.20, fastFactor: 2),
            "claude-fable-5-1": anthropic(10, 50, cacheRead: 0.25),
            "claude-fable-5": anthropic(10, 50, cacheRead: 1.0),
            "claude-opus-5-5": anthropic(4, 20, cacheRead: 0.20, fastFactor: 2),
            "claude-opus-5": anthropic(5, 25, cacheRead: 0.50),
            "claude-opus-4-8": anthropic(5, 25, cacheRead: 0.50),
            "claude-opus-4-7": anthropic(5, 25, cacheRead: 0.50),
            "claude-opus-4-6": anthropic(5, 25, cacheRead: 0.50),
            "claude-sonnet-5-5": anthropic(2, 10, cacheRead: 0.10),
            "claude-sonnet-5": anthropic(2, 10, cacheRead: 0.20),
            "claude-sonnet-4-6": anthropic(3, 15, cacheRead: 0.30),
            "claude-haiku-4-5": anthropic(1, 5, cacheRead: 0.10),
        ]
        var haiku = anthropic(0.10, 0.50, cacheRead: 0.01)
        haiku.longContextThreshold = 100_000
        haiku.longContext = anthropic(0.50, 2.50, cacheRead: 0.05).standard
        table["claude-haiku-5-5"] = haiku
        table["gpt-6.2-astra"] = openAI(
            card(8, 0.40, 40, writes: [10, 20]), long: card(16, 0.80, 60, writes: [20, 40]))
        table["gpt-6.2-sol"] = openAI(card(2, 0.10, 10, writes: [2.5, 5]), long: card(4, 0.20, 15, writes: [5, 10]))
        table["gpt-6-astra"] = openAI(
            card(10, 1.0, 50, writes: [12.5, 25]), long: card(20, 2.0, 75, writes: [25, 50]))
        table["gpt-6.1-sol"] = openAI(card(2, 0.10, 10, writes: [2.5, 5]), long: card(4, 0.20, 15, writes: [5, 10]))
        table["gpt-6.1-terra"] = openAI(
            card(1, 0.05, 5, writes: [1.25, 2.5]), long: card(2, 0.10, 7.5, writes: [2.5, 5]))
        table["gpt-6-luna"] = openAI(
            card(0.10, 0.01, 0.50, writes: [0.125, 0.25]), long: card(0.20, 0.02, 0.75, writes: [0.25, 0.50]))
        table["gpt-6-sol"] = openAI(card(2, 0.20, 10, writes: [2.5, 5]), long: card(4, 0.40, 15, writes: [5, 10]))
        table["gpt-5.6-sol"] = openAI(card(4, 0.40, 20, writes: [5, 10]), long: card(8, 0.80, 30, writes: [10, 20]))
        table["gpt-5.6-terra"] = openAI(
            card(2, 0.20, 12, writes: [2.5, 5]), long: card(4, 0.40, 18, writes: [5, 10]))
        table["gpt-5.6-luna"] = openAI(
            card(0.20, 0.02, 1.20, writes: [0.25, 0.50]), long: card(0.40, 0.04, 1.80, writes: [0.50, 1.00]))
        table["gpt-5.5"] = openAI(card(5, 0.50, 30), long: card(10, 1.0, 45))
        table["gpt-5.4"] = openAI(card(2.5, 0.25, 15), long: card(5, 0.50, 22.5))
        return table
    }()

    /// Finds a model's price, tolerating a provider prefix ("anthropic/claude-opus-5-5") and a date
    /// suffix ("claude-haiku-4-5-20251001"). Aliases such as "sonnet" are not guessed.
    public static func price(for model: String) -> ModelPrice? {
        var name = model.lowercased()
        if let slash = name.lastIndex(of: "/") { name = String(name[name.index(after: slash)...]) }
        if let price = models[name] { return price }
        if let dash = name.lastIndex(of: "-"), name[name.index(after: dash)...].count == 8,
            name[name.index(after: dash)...].allSatisfy(\.isASCIIDigit)
        {
            return models[String(name[..<dash])]
        }
        return nil
    }
}

public struct CostEstimate: Equatable, Sendable {
    public var usd: Double?
    public var source: CostSource
}

public enum CostEstimator {
    /// Agent-recorded cost wins; otherwise list prices; otherwise unknown (never $0).
    public static func cost(of record: UsageRecord) -> CostEstimate {
        if let reported = record.reportedCostUSD, reported.isFinite, reported >= 0 {
            return CostEstimate(usd: reported, source: .agent)
        }
        guard let price = PriceTable.price(for: record.model),
            let rates = price.rates(for: record.usage, speed: record.speed)
        else { return CostEstimate(usd: nil, source: .unknown) }
        return CostEstimate(usd: rates.cost(record.usage), source: .estimated)
    }
}
