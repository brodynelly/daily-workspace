import DailyCore
import XCTest

@testable import DailyWorkspace

private struct FixedDetector: SentinelDetector {
    let id = "inbox.stale"
    let area = SentinelArea.inbox
    let paths: [String]

    func detect(_ snapshot: SentinelSnapshot, tuning: SentinelTuning) -> [SentinelCandidate] {
        paths.map {
            SentinelCandidate(
                detector: id, area: area, title: "Untouched: \($0)",
                evidence: [SentinelEvidence(kind: .notePath, id: $0)], severity: .low, stateKey: "1")
        }
    }
}

@MainActor
final class SentinelSchedulerTests: XCTestCase {
    private var folder: URL!
    private var date = Date(timeIntervalSince1970: 1_796_000_000)
    private var enabled = true
    private var delivered: [[SentinelFinding]] = []

    override func setUp() {
        super.setUp()
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("sentinel-\(UUID().uuidString)")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
        super.tearDown()
    }

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    private func makeScheduler(paths: [String], settings: SentinelSettings = SentinelSettings()) -> SentinelScheduler {
        let scheduler = SentinelScheduler(
            store: SentinelLedgerStore(url: folder.appendingPathComponent("sentinel.json")),
            isEnabled: { [unowned self] in enabled }, settings: { settings }, now: { [unowned self] in date },
            calendar: calendar)
        scheduler.detectors = [FixedDetector(paths: paths)]
        scheduler.makeSnapshot = { [unowned self] in
            SentinelSnapshot(now: date, calendar: calendar, sources: [.inbox: .available])
        }
        scheduler.makeSession = { _ in nil }
        scheduler.deliver = { [unowned self] findings in delivered.append(findings) }
        return scheduler
    }

    func testSweepRecordsFindingsAndSaysWhyTheModelStepWasSkipped() async {
        let scheduler = makeScheduler(paths: ["00-inbox/a.md"])
        await scheduler.sweep(reason: .manual)
        XCTAssertEqual(scheduler.visible.map(\.candidate.evidence[0].id), ["00-inbox/a.md"])
        guard case .limited = scheduler.activity else { return XCTFail("expected limited, got \(scheduler.activity)") }
        let reloaded = makeScheduler(paths: [])
        XCTAssertEqual(reloaded.ledger.findings.count, 1, "findings survive a relaunch")
    }

    func testDigestGoesOutOnceAtADigestMomentAndNeverInQuietHours() async {
        // 08:00 and 16:00 digests, quiet 20:00 to 08:00 (UTC here).
        var settings = SentinelSettings()
        settings.huntTime = 23 * 60 + 59
        let scheduler = makeScheduler(paths: ["00-inbox/a.md"], settings: settings)
        date = calendar.date(from: DateComponents(year: 2026, month: 12, day: 7, hour: 21))!
        await scheduler.tick()
        XCTAssertTrue(delivered.isEmpty, "quiet hours")
        date = calendar.date(from: DateComponents(year: 2026, month: 12, day: 8, hour: 9))!
        await scheduler.tick()
        XCTAssertEqual(delivered.count, 1)
        await scheduler.tick()
        XCTAssertEqual(delivered.count, 1, "each finding goes out once")
    }

    func testOffDoesNothing() async {
        enabled = false
        let scheduler = makeScheduler(paths: ["00-inbox/a.md"])
        await scheduler.tick()
        XCTAssertEqual(scheduler.activity, .off)
        XCTAssertTrue(scheduler.ledger.findings.isEmpty)
    }

    func testFeedbackHidesAFinding() async {
        let scheduler = makeScheduler(paths: ["00-inbox/a.md"])
        await scheduler.sweep(reason: .manual)
        scheduler.record(.notAHole, for: scheduler.visible[0].id)
        XCTAssertTrue(scheduler.visible.isEmpty)
    }
}
