import XCTest

@testable import AgentSessionsCore

final class UsageSummaryTests: XCTestCase {
    private func calendar(_ zone: String) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: zone) ?? .gmt
        return calendar
    }

    private func milliseconds(_ iso: String) throws -> Int64 {
        try XCTUnwrap(Timestamp.milliseconds(iso: iso), iso)
    }

    func testDaysAreBucketedInTheCalendarsTimeZone() throws {
        let records = [
            usageRecord("before", at: try milliseconds("2026-11-26T07:59:00Z")),
            usageRecord("after", at: try milliseconds("2026-11-26T08:01:00Z")),
        ]
        let pacific = UsageSummary.build(records, fromMs: 0, toMs: .max, calendar: calendar("America/Los_Angeles"))
        XCTAssertEqual(pacific.byDay.map(\.day), ["2026-11-25", "2026-11-26"], "either side of Pacific midnight")
        XCTAssertEqual(pacific.byDay.map(\.totals.responses), [1, 1])

        let utc = UsageSummary.build(records, fromMs: 0, toMs: .max, calendar: calendar("UTC"))
        XCTAssertEqual(utc.byDay.map(\.day), ["2026-11-26"])
        XCTAssertEqual(utc.byDay.first?.totals.responses, 2)
    }

    func testTotalsSplitReportedFromEstimatedAndCountUnpriced() throws {
        let records = [
            usageRecord(
                "pi", agent: .pi, model: "gpt-6.1-sol", usage: TokenUsage(input: 10, output: 10), reported: 0.25),
            usageRecord("cc", usage: TokenUsage(input: 1_000_000, output: 100_000)),
            usageRecord("alias", model: "sonnet", usage: TokenUsage(input: 500, output: 50)),
            usageRecord("codex", agent: .codex, model: "unknown", usage: TokenUsage(input: 7, output: 3)),
        ]
        let summary = UsageSummary.build(records, fromMs: 1, toMs: 2, calendar: calendar("UTC"))
        XCTAssertEqual(summary.fromMs, 1)
        XCTAssertEqual(summary.toMs, 2)
        XCTAssertEqual(summary.totals.responses, 4)
        XCTAssertEqual(summary.totals.reportedUSD, 0.25, accuracy: 1e-12)
        XCTAssertEqual(summary.totals.estimatedUSD, 6.0, accuracy: 1e-9, "1M in at $4 + 100K out at $20")
        XCTAssertEqual(summary.totals.knownUSD, 6.25, accuracy: 1e-9)
        XCTAssertEqual(summary.totals.unpricedResponses, 2)
        XCTAssertEqual(
            summary.totals.tokens, TokenUsage(input: 1_000_517, output: 100_063), "unpriced tokens still count")

        let claude = try XCTUnwrap(summary.byAgent[.claude])
        XCTAssertEqual(claude.responses, 2)
        XCTAssertEqual(claude.estimatedUSD, 6, accuracy: 1e-9)
        XCTAssertEqual(claude.unpricedResponses, 1)
        XCTAssertEqual(summary.byAgent[.pi]?.reportedUSD ?? 0, 0.25, accuracy: 1e-12)
        XCTAssertEqual(summary.byAgent[.pi]?.estimatedUSD, 0)
        XCTAssertEqual(summary.byAgent[.codex]?.unpricedResponses, 1)
        XCTAssertNil(summary.byAgent[.omp])

        XCTAssertEqual(summary.byModel.map(\.model), ["claude-opus-5-5", "sonnet", "gpt-6.1-sol", "unknown"])
        XCTAssertEqual(summary.priceTableAsOf, PriceTable.asOf)
    }

    func testEmptyInputGivesEmptyTotals() {
        let summary = UsageSummary.build([], fromMs: 0, toMs: 1)
        XCTAssertEqual(summary.totals, UsageTotals())
        XCTAssertTrue(summary.byDay.isEmpty)
        XCTAssertTrue(summary.byModel.isEmpty)
    }

    func testStartOfDayIsLocalMidnight() throws {
        let now = Date(timeIntervalSince1970: Double(try milliseconds("2026-11-26T07:59:00Z")) / 1000)
        let pacific = calendar("America/Los_Angeles")
        XCTAssertEqual(
            UsageSummary.startOfDay(daysBack: 0, now: now, calendar: pacific), try milliseconds("2026-11-25T08:00:00Z"))
        XCTAssertEqual(
            UsageSummary.startOfDay(daysBack: 6, now: now, calendar: pacific), try milliseconds("2026-11-19T08:00:00Z"))
        XCTAssertEqual(
            UsageSummary.startOfDay(daysBack: 0, now: now, calendar: calendar("UTC")),
            try milliseconds("2026-11-26T00:00:00Z"))
    }
}
