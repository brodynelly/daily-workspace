import DailyCore
import Foundation
import XCTest

final class SentinelCoreTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Chicago")!
        return calendar
    }

    private func at(_ hour: Int, _ minute: Int = 0, day: Int = 7) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    private func candidate(
        _ detector: String = "inbox.stale", path: String = "00-inbox/a.md", state: String = "1",
        area: SentinelArea = .inbox, severity: SentinelSeverity = .low
    ) -> SentinelCandidate {
        SentinelCandidate(
            detector: detector, area: area, title: "Inbox note untouched: \(path)",
            evidence: [SentinelEvidence(kind: .notePath, id: path)], severity: severity, stateKey: state)
    }

    // MARK: Settings

    func testSettingsClampAndKeepDefaultsForBadKeys() throws {
        let decoded = try JSONDecoder().decode(
            SentinelSettings.self,
            from: Data(#"{"sweepMinutes":1,"digestTimes":[960,480,480,9999],"dailyTokenCap":"lots"}"#.utf8))
        XCTAssertTrue(decoded.enabled)
        XCTAssertEqual(decoded.sweepMinutes, 10)
        XCTAssertEqual(decoded.digestTimes, [480, 960, 1_439])
        XCTAssertEqual(decoded.dailyTokenCap, SentinelSettings().dailyTokenCap)
        let settings = try JSONDecoder().decode(WorkspaceSettings.self, from: Data("{}".utf8))
        XCTAssertEqual(settings.sentinel, SentinelSettings())
    }

    func testQuietHoursCrossMidnightAndDigestNeverInterrupts() {
        let settings = SentinelSettings()
        XCTAssertTrue(settings.isQuiet(at: at(21), calendar: calendar))
        XCTAssertTrue(settings.isQuiet(at: at(7, 59), calendar: calendar))
        XCTAssertFalse(settings.isQuiet(at: at(8), calendar: calendar))
        XCTAssertNil(settings.dueDigest(lastDigest: nil, now: at(7, 30), calendar: calendar), "quiet")
        XCTAssertEqual(settings.dueDigest(lastDigest: nil, now: at(9), calendar: calendar), at(8))
        XCTAssertNil(settings.dueDigest(lastDigest: at(8), now: at(15), calendar: calendar), "already delivered")
        XCTAssertEqual(settings.dueDigest(lastDigest: at(8), now: at(17), calendar: calendar), at(16))
        XCTAssertNil(
            settings.dueDigest(lastDigest: at(8), now: at(21), calendar: calendar),
            "a missed 16:00 digest waits until quiet hours end")
        XCTAssertEqual(settings.dueHunt(lastHunt: nil, now: at(7, 45), calendar: calendar), at(7, 30))
        XCTAssertNil(settings.dueHunt(lastHunt: at(7, 31), now: at(12), calendar: calendar))
    }

    func testDigestAndHuntKeepTheirWallClockTimeAcrossDaylightSaving() {
        let settings = SentinelSettings()
        func local(_ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
            calendar.date(from: DateComponents(year: 2027, month: month, day: day, hour: hour, minute: minute))!
        }
        // America/Chicago springs forward on 2027-03-14 and falls back on 2027-11-07.
        for (month, day) in [(3, 14), (11, 7)] {
            XCTAssertEqual(
                settings.dueDigest(lastDigest: nil, now: local(month, day, 9), calendar: calendar),
                local(month, day, 8))
            XCTAssertEqual(
                settings.dueHunt(lastHunt: nil, now: local(month, day, 9), calendar: calendar),
                local(month, day, 7, 30))
        }
    }

    // MARK: Ledger

    func testMergeDedupesResolvesAndReopensOnlyWhenStateChanges() {
        var ledger = SentinelLedger()
        let first = candidate()
        let result1 = ledger.merge([first, first], checkedAreas: [.inbox], now: at(9))
        XCTAssertEqual(result1, [first])
        let retry = ledger.merge([first], checkedAreas: [.inbox], now: at(9, 30))
        XCTAssertEqual(retry, [first], "no verdict yet (the review failed), so it is judged again")
        let verdict = SentinelTriage(keep: true, severity: .low, why: "w", nextStep: "n", model: "m")
        ledger.applyTriage([first.fingerprint: verdict], now: at(9, 30))
        let result2 = ledger.merge([first], checkedAreas: [.inbox], now: at(10))
        XCTAssertEqual(result2, [], "already judged")
        XCTAssertEqual(ledger.visible(at: at(10)).count, 1)

        let id = ledger.findings[0].id
        ledger.record(.notAHole, for: id, now: at(10))
        let result3 = ledger.merge([first], checkedAreas: [.inbox], now: at(11))
        XCTAssertEqual(result3, [], "dismissed, unchanged")
        XCTAssertTrue(ledger.visible(at: at(11)).isEmpty)
        let moved = candidate(state: "2")
        let result4 = ledger.merge([moved], checkedAreas: [.inbox], now: at(12))
        XCTAssertEqual(result4, [moved], "its note changed")

        let result5 = ledger.merge([], checkedAreas: [.calendar], now: at(13))
        XCTAssertEqual(result5, [])
        XCTAssertEqual(ledger.visible(at: at(13)).count, 1, "an area that was not read keeps its findings")
        ledger.merge([], checkedAreas: [.inbox], now: at(14))
        XCTAssertTrue(ledger.visible(at: at(14)).isEmpty, "gone from a checked area means resolved")
        let back = ledger.merge([moved], checkedAreas: [.inbox], now: at(15))
        XCTAssertEqual(back, [moved], "a resolved hole that comes back unchanged reopens")
        XCTAssertEqual(ledger.visible(at: at(15)).count, 1)
    }

    func testNoteFindingsDoNotCarryAcrossVaults() {
        var ledger = SentinelLedger()
        ledger.useVault("/vaults/a")
        let ticket = SentinelCandidate(
            detector: "luuna.stalled", area: .luuna, title: "Ticket DW-2 stalled",
            evidence: [SentinelEvidence(kind: .ticketID, id: "DW-2")], severity: .medium)
        ledger.merge([candidate(), ticket], checkedAreas: [.inbox, .luuna], now: at(9))
        ledger.record(.notAHole, for: ledger.findings[0].id, now: at(9))
        ledger.useVault(nil)
        XCTAssertEqual(ledger.findings.count, 2, "no vault selected changes nothing")
        ledger.useVault("/vaults/b")
        XCTAssertEqual(ledger.findings.map(\.candidate.detector), ["luuna.stalled"])
        XCTAssertEqual(ledger.merge([candidate()], checkedAreas: [.inbox], now: at(10)), [candidate()])
    }

    func testUncitedCandidatesAreNeverStored() {
        var ledger = SentinelLedger()
        let uncited = SentinelCandidate(
            detector: "x", area: .inbox, title: "t", evidence: [], severity: .high, stateKey: "1")
        let result6 = ledger.merge([uncited], checkedAreas: [.inbox], now: at(9))
        XCTAssertTrue(result6.isEmpty)
        XCTAssertTrue(ledger.findings.isEmpty)
    }

    func testFeedbackTunesTheDetector() {
        var ledger = SentinelLedger()
        ledger.merge(
            [candidate(path: "a.md"), candidate(path: "b.md"), candidate(path: "c.md")], checkedAreas: [.inbox],
            now: at(9))
        ledger.record(.notAHole, for: ledger.findings[0].id, now: at(9))
        XCTAssertEqual(ledger.tuning.level(for: "inbox.stale"), 0)
        ledger.record(.notAHole, for: ledger.findings[1].id, now: at(9))
        XCTAssertEqual(ledger.tuning.level(for: "inbox.stale"), 1)
        XCTAssertEqual(ledger.tuning.factor(for: "inbox.stale"), 1.5)
        ledger.record(.useful, for: ledger.findings[2].id, now: at(9))
        XCTAssertEqual(ledger.tuning.level(for: "inbox.stale"), 0)
    }

    func testTriageHidesDroppedFindingsAndRaisesSeverity() {
        var ledger = SentinelLedger()
        let keep = candidate(path: "a.md")
        let drop = candidate(path: "b.md")
        ledger.merge([keep, drop], checkedAreas: [.inbox], now: at(9))
        let answer = """
            Here you go:
            ```json
            [{"id":"c1","keep":true,"severity":"high","why":"Due Friday.","next_step":"Reply to Sam."},
             {"id":"c2","keep":false,"severity":"low","why":"Done.","next_step":""},
             {"id":"c9","keep":true}, {"id":"c1"}]
            ```
            """
        let triage = SentinelPrompts.parseTriage(answer, candidates: [keep, drop], model: "deepseek/deepseek-v4-flash")
        XCTAssertEqual(triage.count, 2)
        ledger.applyTriage(triage, now: at(9))
        let visible = ledger.visible(at: at(9))
        XCTAssertEqual(visible.map(\.candidate.evidence[0].id), ["a.md"])
        XCTAssertEqual(visible[0].effectiveSeverity, .high)
        XCTAssertEqual(visible[0].triage?.nextStep, "Reply to Sam.")
        XCTAssertTrue(SentinelPrompts.parseTriage("no json", candidates: [keep], model: "m").isEmpty)
        let hostile = #"[{"id":"c-9223372036854775808","keep":true},{"id":"c0","keep":true}]"#
        XCTAssertTrue(SentinelPrompts.parseTriage(hostile, candidates: [keep], model: "m").isEmpty)
        XCTAssertTrue(SentinelPrompts.parseTriage(#"[{"id":"c1","keep":true}]"#, candidates: [], model: "m").isEmpty)
    }

    func testDigestDeliversEachFindingOnceAndSnoozeBringsItBack() {
        var ledger = SentinelLedger()
        ledger.merge([candidate()], checkedAreas: [.inbox], now: at(9))
        XCTAssertEqual(ledger.undelivered(at: at(9)).count, 1)
        ledger.markDelivered(ledger.undelivered(at: at(9)).map(\.id), digestAt: at(16))
        XCTAssertTrue(ledger.undelivered(at: at(16)).isEmpty)
        XCTAssertEqual(ledger.lastDigestAt, at(16))
        ledger.snooze(ledger.findings[0].id, until: at(9, day: 8), now: at(16))
        XCTAssertTrue(ledger.visible(at: at(17)).isEmpty)
        XCTAssertEqual(ledger.undelivered(at: at(9, day: 8)).count, 1)
    }

    func testHuntFindingsMustCiteWhatToolsReturned() {
        let answer = """
            [{"title":"Promise to Sam has no follow-up","area":"commitments","severity":"high",
              "evidence":[{"kind":"notePath","id":"daily/2026-12-03.md"}],"why":"w","next_step":"n"},
             {"title":"Invented","evidence":[{"kind":"notePath","id":"made-up.md"}]},
             {"title":"Half cited","evidence":[{"kind":"notePath","id":"daily/2026-12-03.md"},
              {"kind":"ticketID","id":"nope"}]}]
            """
        let found = SentinelPrompts.parseHunt(answer, citedIDs: ["daily/2026-12-03.md"], model: "m")
        XCTAssertEqual(found.map(\.0.title), ["Promise to Sam has no follow-up"])
        var ledger = SentinelLedger()
        let result7 = ledger.addHunt(found, now: at(7, 30))
        XCTAssertEqual(result7, 1)
        let result8 = ledger.addHunt(found, now: at(7, 31))
        XCTAssertEqual(result8, 0, "the same hole is not added twice")
        ledger.merge([], checkedAreas: Set(SentinelArea.allCases), now: at(9))
        XCTAssertEqual(ledger.visible(at: at(9)).count, 1, "only the person closes a hunt finding")
        let moved = #"""
            [{"title":"Dentist moved but the reminder did not",
              "evidence":[{"kind":"notePath","id":"daily/2026-12-03.md"}]}]
            """#
        let other = SentinelPrompts.parseHunt(
            moved,
            citedIDs: ["daily/2026-12-03.md"], model: "m"
        )
        XCTAssertEqual(ledger.addHunt(other, now: at(10)), 1, "a different hole in the same note is its own finding")
    }

    func testTokenBudgetResetsEachDay() {
        var ledger = SentinelLedger()
        ledger.addTokens(1_000, at: at(9), calendar: calendar)
        ledger.addTokens(500, at: at(10), calendar: calendar)
        XCTAssertEqual(ledger.tokensUsed(on: at(11), calendar: calendar), 1_500)
        XCTAssertEqual(ledger.tokensUsed(on: at(9, day: 8), calendar: calendar), 0)
    }

    func testLedgerRoundTripsAndMovesACorruptFileAside() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("sentinel-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = SentinelLedgerStore(url: folder.appendingPathComponent("sentinel.json"))
        XCTAssertEqual(try store.load(), SentinelLedger())
        var ledger = SentinelLedger()
        ledger.merge([candidate()], checkedAreas: [.inbox], now: at(9))
        ledger.snooze(ledger.findings[0].id, until: at(12), now: at(9))
        try store.save(ledger)
        XCTAssertEqual(try store.load(), ledger)
        try Data("not json".utf8).write(to: store.url)
        XCTAssertThrowsError(try store.load())
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.url.path))
    }
}
