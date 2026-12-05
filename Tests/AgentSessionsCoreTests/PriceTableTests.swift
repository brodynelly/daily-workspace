import XCTest

@testable import AgentSessionsCore

final class PriceTableTests: XCTestCase {
    private func cost(
        _ model: String, _ usage: TokenUsage, speed: String? = nil, reported: Double? = nil
    ) -> CostEstimate {
        CostEstimator.cost(
            of: UsageRecord(
                agent: .claude, responseKey: "k", sessionID: "S", model: model, timestampMs: 0, usage: usage,
                speed: speed, reportedCostUSD: reported))
    }

    func testOpusFiveFiveListRates() throws {
        let price = try XCTUnwrap(PriceTable.price(for: "claude-opus-5-5"))
        XCTAssertEqual(
            price.standard, TokenRates(input: 4, output: 20, cacheRead: 0.20, cacheWriteShort: 5, cacheWriteLong: 8))
        let million = TokenUsage(
            input: 1_000_000, cacheRead: 1_000_000, cacheWriteShort: 1_000_000, cacheWriteLong: 1_000_000,
            output: 1_000_000)
        let estimate = cost("claude-opus-5-5", million)
        XCTAssertEqual(estimate.source, .estimated)
        XCTAssertEqual(estimate.usd ?? 0, 4 + 20 + 0.20 + 5 + 8, accuracy: 1e-9)

        // The documented transcript line: reasoning is part of output, never billed twice.
        let line = TokenUsage(
            input: 10, cacheRead: 100, cacheWriteShort: 20, cacheWriteLong: 30, output: 7, reasoning: 3)
        XCTAssertEqual(cost("claude-opus-5-5", line).usd ?? 0, 0.000_540, accuracy: 1e-12)
    }

    func testAnthropicCacheWritesAreOneAndAQuarterAndTwiceInput() {
        for (name, price) in PriceTable.models where name.hasPrefix("claude-") {
            XCTAssertEqual(price.standard.cacheWriteShort, price.standard.input * 1.25, accuracy: 1e-12, name)
            XCTAssertEqual(price.standard.cacheWriteLong, price.standard.input * 2, accuracy: 1e-12, name)
        }
    }

    func testHaikuFiveFiveSwitchesToItsLongRateCardAbove100KPromptTokens() {
        let atThreshold = cost("claude-haiku-5-5", TokenUsage(input: 100_000, output: 1_000))
        let atThresholdMicros: Double = 100_000 * 0.10 + 1_000 * 0.50
        XCTAssertEqual(atThreshold.usd ?? 0, atThresholdMicros / 1e6, accuracy: 1e-12)
        // Cached prompt tokens count toward the threshold.
        let above = cost(
            "claude-haiku-5-5", TokenUsage(input: 1_000, cacheRead: 99_001, cacheWriteLong: 10, output: 1_000))
        let aboveInput: Double = 1_000 * 0.50 + 99_001 * 0.05
        let aboveRest: Double = 10 * 1.0 + 1_000 * 2.50
        XCTAssertEqual(above.usd ?? 0, (aboveInput + aboveRest) / 1e6, accuracy: 1e-12)
    }

    func testOpenAIRatesDoubleAbove272KPromptTokens() {
        let short = cost("gpt-6.1-sol", TokenUsage(input: 272_000, output: 1_000))
        let shortMicros: Double = 272_000 * 2 + 1_000 * 10
        XCTAssertEqual(short.usd ?? 0, shortMicros / 1e6, accuracy: 1e-12)
        let long = cost(
            "gpt-6.1-sol", TokenUsage(input: 200_000, cacheRead: 72_000, cacheWriteShort: 1, output: 1_000))
        let longInput: Double = 200_000 * 4 + 72_000 * 0.20
        let longRest: Double = 1 * 5 + 1_000 * 15
        XCTAssertEqual(long.usd ?? 0, (longInput + longRest) / 1e6, accuracy: 1e-12)
    }

    func testFastSpeedDoublesOpusAndIsUnknownWithoutFastRates() {
        let usage = TokenUsage(input: 1_000, cacheRead: 2_000, cacheWriteShort: 300, cacheWriteLong: 400, output: 500)
        let standard = cost("claude-opus-5-5", usage, speed: "standard").usd ?? 0
        let fast = cost("claude-opus-5-5", usage, speed: "fast")
        XCTAssertEqual(fast.source, .estimated)
        XCTAssertEqual(fast.usd ?? 0, standard * 2, accuracy: 1e-12)
        XCTAssertGreaterThan(standard, 0)
        for model in ["claude-sonnet-5-5", "claude-haiku-5-5", "gpt-6.1-sol"] {
            let unknown = cost(model, usage, speed: "fast")
            XCTAssertNil(unknown.usd, model)
            XCTAssertEqual(unknown.source, .unknown, model)
        }
    }

    func testProviderPrefixDateSuffixAndCaseResolve() {
        XCTAssertNotNil(PriceTable.models["claude-opus-5-5"])
        XCTAssertEqual(PriceTable.price(for: "anthropic/claude-opus-5-5"), PriceTable.models["claude-opus-5-5"])
        XCTAssertEqual(PriceTable.price(for: "claude-haiku-4-5-20251001"), PriceTable.models["claude-haiku-4-5"])
        XCTAssertEqual(PriceTable.price(for: "openrouter/openai/gpt-6.1-sol"), PriceTable.models["gpt-6.1-sol"])
        XCTAssertEqual(PriceTable.price(for: "Claude-Opus-5-5"), PriceTable.models["claude-opus-5-5"])
        XCTAssertNil(PriceTable.price(for: "claude-opus-5-5-2025"), "a short numeric suffix is not a date")
        XCTAssertNil(PriceTable.price(for: "claude-unreleased-20251001"))
    }

    func testAliasesAreUnknownNeverZero() {
        for alias in ["sonnet", "opus", "haiku", "unknown", "", "default"] {
            XCTAssertNil(PriceTable.price(for: alias), alias)
            let estimate = cost(alias, TokenUsage(input: 1_000, output: 1_000))
            XCTAssertNil(estimate.usd, alias)
            XCTAssertEqual(estimate.source, .unknown, alias)
        }
    }

    func testReportedCostWinsOverTheTable() {
        let usage = TokenUsage(input: 1_000_000, output: 1_000_000)
        XCTAssertEqual(cost("claude-opus-5-5", usage, reported: 0.5), CostEstimate(usd: 0.5, source: .agent))
        XCTAssertEqual(cost("sonnet", usage, reported: 0.25), CostEstimate(usd: 0.25, source: .agent))
        XCTAssertEqual(cost("claude-opus-5-5", usage, reported: 0), CostEstimate(usd: 0, source: .agent))
        for nonsense in [-1, Double.nan, .infinity] {
            XCTAssertEqual(cost("claude-opus-5-5", usage, reported: nonsense).source, .estimated, "\(nonsense)")
        }
    }
}
