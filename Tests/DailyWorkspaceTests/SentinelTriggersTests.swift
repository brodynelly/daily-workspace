import Combine
import DailyCore
import EventKit
import Foundation
import XCTest

@testable import DailyWorkspace

@MainActor
final class SentinelTriggersTests: XCTestCase {
    private let root = URL(fileURLWithPath: "/Users/someone/vault-for-sentinel-tests", isDirectory: true)

    // MARK: Vault

    func testInScopeNoteChangeFiresOnceAfterTwoMinutes() {
        let harness = Harness(root: root)
        harness.triggers.vaultEventsArrived(paths: [path("01-projects/plan.md")], mustRescan: false)
        harness.triggers.vaultEventsArrived(paths: [path("daily/2026-12-06.md")], mustRescan: false)
        XCTAssertEqual(harness.clock.scheduled.map(\.delay), [120])
        XCTAssertTrue(harness.fired.isEmpty)

        harness.clock.fireAll()
        XCTAssertEqual(harness.fired, [.vaultChanged])

        harness.triggers.vaultEventsArrived(paths: [path("01-projects/plan.md")], mustRescan: false)
        harness.clock.fireAll()
        XCTAssertEqual(harness.fired, [.vaultChanged, .vaultChanged])
    }

    func testOutOfScopeVaultChangesDoNotFire() {
        let harness = Harness(root: root)
        let ignored = [
            path("04-archive/old.md"), path("templates/daily.md"), path(".obsidian/workspace.json"),
            path(".obsidian/notes.md"), path("_private/x.md"), path("00-inbox/automation/run.md"),
            path("00-inbox/.ingest/raw.md"), path("00-inbox/kb-intake/a.md"), path("01-projects/team-board.md"),
            path("01-projects/plan.txt"), path("01-projects"), "/Users/someone/other/plan.md",
            "/Users/someone/vault-for-sentinel-tests-2/plan.md",
        ]
        harness.triggers.vaultEventsArrived(paths: ignored, mustRescan: false)
        XCTAssertTrue(harness.clock.scheduled.isEmpty)
    }

    func testMovedInScopeFolderFires() {
        let harness = Harness(root: root)
        harness.triggers.vaultEventsArrived(
            paths: [path("04-archive/old"), path(".obsidian/plugins")],
            movedFolders: [path("04-archive/old"), path(".obsidian/plugins")], mustRescan: false)
        XCTAssertTrue(harness.clock.scheduled.isEmpty)
        harness.triggers.vaultEventsArrived(
            paths: [path("00-inbox/meeting")], movedFolders: [path("00-inbox/meeting")], mustRescan: false)
        harness.clock.fireAll()
        XCTAssertEqual(harness.fired, [.vaultChanged])
        XCTAssertFalse(SentinelTriggers.isInScopeFolder(root.path, root: root))
    }

    func testDroppedEventsFire() {
        let harness = Harness(root: root)
        harness.triggers.vaultEventsArrived(paths: [], mustRescan: true)
        harness.clock.fireAll()
        XCTAssertEqual(harness.fired, [.vaultChanged])
    }

    func testScopeRules() throws {
        XCTAssertTrue(SentinelTriggers.isInScopeNote(path("00-inbox/idea.md"), root: root))
        XCTAssertTrue(SentinelTriggers.isInScopeNote(path("Daily/Note.MD"), root: root))
        XCTAssertFalse(SentinelTriggers.isInScopeNote(root.path, root: root))
        XCTAssertFalse(SentinelTriggers.isInScopeNote(path("x/../../escape.md"), root: root))

        let vault = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: vault) }
        try FileManager.default.createDirectory(
            at: vault.appendingPathComponent("01-projects/tool/.git"), withIntermediateDirectories: true)
        // A nested repository is out of scope; the real path (`/private/var`) and the given path both resolve.
        for base in [vault.path, SentinelTriggers.canonicalPath(vault)] {
            XCTAssertFalse(SentinelTriggers.isInScopeNote(base + "/01-projects/tool/README.md", root: vault))
            XCTAssertTrue(SentinelTriggers.isInScopeNote(base + "/01-projects/plan.md", root: vault))
        }
    }

    // MARK: Calendar

    func testCalendarStoreChangeFires() {
        let harness = Harness(root: root)
        harness.center.post(name: .EKEventStoreChanged, object: nil)
        harness.center.post(name: .EKEventStoreChanged, object: nil)
        XCTAssertEqual(harness.clock.scheduled.map(\.delay), [120])
        harness.clock.fireAll()
        XCTAssertEqual(harness.fired, [.calendarChanged])
    }

    // MARK: Luuna

    func testLuunaFiresOnlyWhenAReadValueChanges() async {
        let reader = WorkReaderFake()
        reader.setTickets(Data(#"[{"id":"t","project_id":"p","revision":1,"title":"Open","status":"open"}]"#.utf8))
        let store = LuunaWorkStore(reader: reader, now: { Date(timeIntervalSince1970: 1) })
        store.connect(origin: .standard, token: "token", projectID: "p")
        let harness = Harness(root: root, luuna: SentinelTriggers.luunaChanges(of: store))

        await store.refresh()  // First read: not a change.
        await store.refresh()  // Same values: not a change.
        XCTAssertTrue(harness.clock.scheduled.isEmpty)

        reader.setFailure(.unavailable(.timedOut))
        await store.refresh()  // A failed read keeps the last good value.
        reader.setFailure(nil)
        XCTAssertTrue(harness.clock.scheduled.isEmpty)

        reader.setTickets(Data(#"[{"id":"t","project_id":"p","revision":2,"title":"Open","status":"done"}]"#.utf8))
        await store.refresh()
        XCTAssertEqual(harness.clock.scheduled.map(\.delay), [120])
        harness.clock.fireAll()
        XCTAssertEqual(harness.fired, [.luunaChanged])

        store.connect(origin: .standard, token: "token", projectID: "q")  // A project switch resets: not a change.
        await store.refresh()
        XCTAssertEqual(harness.clock.scheduled.count, 1)

        reader.setBoard(Data(#"{"columns":[{"column":{"id":"todo","title":"To do"},"cards":[]}]}"#.utf8))
        await store.refresh()
        harness.clock.fireAll()
        XCTAssertEqual(harness.fired, [.luunaChanged, .luunaChanged])
    }

    func testLuunaStateDiffRules() {
        let first = [LuunaTicketRecord]()
        let empty = SentinelLuunaState()
        let read = SentinelLuunaState(board: nil, tickets: first)
        XCTAssertFalse(read.differs(from: empty))
        XCTAssertFalse(empty.differs(from: read))
        XCTAssertFalse(read.differs(from: read))
    }

    // MARK: Debounce and lifecycle

    func testReasonsAreDebouncedSeparately() {
        let harness = Harness(root: root)
        harness.triggers.vaultEventsArrived(paths: [path("a.md")], mustRescan: false)
        harness.triggers.calendarChanged()
        harness.triggers.calendarChanged()
        harness.triggers.vaultEventsArrived(paths: [path("b.md")], mustRescan: false)
        XCTAssertEqual(harness.clock.scheduled.count, 2)
        harness.clock.fireAll()
        XCTAssertEqual(Set(harness.fired), [.vaultChanged, .calendarChanged])
        XCTAssertEqual(harness.fired.count, 2)
    }

    func testStopCancelsPendingAndIgnoresLaterEvents() {
        let harness = Harness(root: root)
        harness.triggers.calendarChanged()
        harness.triggers.stop()
        XCTAssertFalse(harness.triggers.isRunning)
        XCTAssertEqual(harness.clock.scheduled.map(\.timer.isCancelled), [true])
        harness.clock.fireAll()
        harness.center.post(name: .EKEventStoreChanged, object: nil)
        harness.triggers.vaultEventsArrived(paths: [path("a.md")], mustRescan: true)
        harness.triggers.calendarChanged()
        XCTAssertEqual(harness.clock.scheduled.count, 1)
        XCTAssertTrue(harness.fired.isEmpty)

        harness.triggers.start()
        harness.center.post(name: .EKEventStoreChanged, object: nil)
        harness.clock.fireAll()
        XCTAssertEqual(harness.fired, [.calendarChanged])
    }

    func testNoTriggerBeforeStart() {
        let clock = FakeTriggerClock()
        let center = NotificationCenter()
        let triggers = SentinelTriggers(
            vaultRoot: { [root] in root }, luunaChanges: nil, notificationCenter: center, clock: clock)
        center.post(name: .EKEventStoreChanged, object: nil)
        triggers.calendarChanged()
        triggers.vaultEventsArrived(paths: [path("a.md")], mustRescan: true)
        XCTAssertTrue(clock.scheduled.isEmpty)
    }

    func testTaskClockFiresAfterDelayAndCancels() async {
        let clock = SentinelTaskClock()
        let fired = expectation(description: "fired")
        _ = clock.schedule(after: 0.01) { fired.fulfill() }
        let cancelled = clock.schedule(after: 0.05) { XCTFail("A cancelled timer fired") }
        cancelled.cancel()
        await fulfillment(of: [fired], timeout: 5)
        try? await Task.sleep(nanoseconds: 100_000_000)
    }

    private func path(_ relative: String) -> String {
        root.appendingPathComponent(relative).path
    }
}

@MainActor
private final class Harness {
    let clock = FakeTriggerClock()
    let center = NotificationCenter()
    let triggers: SentinelTriggers
    private(set) var fired: [SentinelSweepReason] = []

    init(root: URL, luuna: AnyPublisher<SentinelLuunaState, Never>? = nil) {
        triggers = SentinelTriggers(
            vaultRoot: { root }, luunaChanges: luuna, notificationCenter: center, clock: clock)
        triggers.onTrigger = { [weak self] reason in self?.fired.append(reason) }
        triggers.start()
    }
}

@MainActor
final class FakeTriggerClock: SentinelTriggerClock {
    final class FakeTimer: SentinelTriggerTimer {
        private(set) var isCancelled = false
        func cancel() { isCancelled = true }
    }

    struct Scheduled {
        let delay: TimeInterval
        let action: @MainActor @Sendable () -> Void
        let timer: FakeTimer
    }

    private(set) var scheduled: [Scheduled] = []
    private var fired = 0

    func schedule(
        after delay: TimeInterval, _ action: @escaping @MainActor @Sendable () -> Void
    ) -> any SentinelTriggerTimer {
        let timer = FakeTimer()
        scheduled.append(Scheduled(delay: delay, action: action, timer: timer))
        return timer
    }

    /// Runs every scheduled action not yet run or cancelled, in order.
    func fireAll() {
        while fired < scheduled.count {
            let next = scheduled[fired]
            fired += 1
            if !next.timer.isCancelled { next.action() }
        }
    }
}
