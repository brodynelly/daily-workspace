import AgentSessionsCore
import XCTest

@testable import DailyWorkspace

@MainActor
final class QuickPanelSessionAttentionTests: XCTestCase {
    private final class Box: @unchecked Sendable {
        private let lock = NSLock()
        private var value: [MergedSession] = []
        var sessions: [MergedSession] {
            get { lock.withLock { value } }
            set { lock.withLock { value = newValue } }
        }
    }

    private func session(
        _ id: String, state: LiveState = .attention, reason: String? = "permission", surface: Surface = .terminal,
        kitty: UInt64? = nil, focused: Bool = false
    ) -> MergedSession {
        var location = SessionLocation()
        location.kittyWindowID = kitty
        location.kittyFocused = focused
        return MergedSession(
            agent: .claude, sessionID: id, state: state, reason: reason, nativeState: nil, surface: surface,
            location: location, cwd: "/w", model: nil, origin: "cli", pid: 1, startedMs: 0, lastActivityMs: 0,
            stateSource: "registry", title: nil)
    }

    private func watcher(_ box: Box, frontmost: String? = nil) -> (QuickPanelSessionAttention, () -> [String]) {
        var notified: [String] = []
        let attention = QuickPanelSessionAttention(
            paths: AgentPaths(home: URL(fileURLWithPath: "/nonexistent")), confirmDelay: 0.05, reminderDelay: 0.4,
            load: { _, _ in box.sessions }, frontmost: { frontmost })
        attention.onNewAttention = { sessions in notified += sessions.map(\.sessionID) }
        return (attention, { notified })
    }

    private func settle() async { try? await Task.sleep(nanoseconds: 200_000_000) }

    func testAttentionPresentAtLaunchNeverOpensThePanel() async {
        let box = Box()
        box.sessions = [session("a")]
        let (attention, notified) = watcher(box)
        await attention.check()
        await settle()
        XCTAssertEqual(notified(), [])
        XCTAssertEqual(attention.sessions.map(\.sessionID), ["a"])
    }

    func testNewAttentionThatLastsNotifiesOnce() async {
        let box = Box()
        let (attention, notified) = watcher(box)
        await attention.check()
        box.sessions = [session("a"), session("b", state: .running, reason: nil)]
        await attention.check()
        await settle()
        await attention.check()
        await settle()
        XCTAssertEqual(notified(), ["a"], "running sessions and repeated checks don't notify")
    }

    func testAttentionAnsweredBeforeTheDelayNeverNotifies() async {
        let box = Box()
        let (attention, notified) = watcher(box)
        await attention.check()
        box.sessions = [session("a")]
        await attention.check()
        box.sessions = []
        await settle()
        XCTAssertEqual(notified(), [])
    }

    func testANewEpisodeAfterAttentionClearsNotifiesAgain() async {
        let box = Box()
        let (attention, notified) = watcher(box)
        await attention.check()
        box.sessions = [session("a")]
        await attention.check()
        await settle()
        box.sessions = []
        await attention.check()
        box.sessions = [session("a")]
        await attention.check()
        await settle()
        XCTAssertEqual(notified(), ["a", "a"])
    }

    func testSessionInFrontWaitsForTheReminderAndThenNotifies() async {
        let box = Box()
        let (attention, notified) = watcher(box, frontmost: "com.anthropic.claudefordesktop")
        await attention.check()
        box.sessions = [session("desk", surface: .claudeDesktop)]
        await attention.check()
        await settle()
        XCTAssertEqual(notified(), [], "you're in its app: no pop yet")
        // The reminder fires 0.4 s after the session appeared; a busy runner can take longer, so wait up to 3 s.
        for _ in 0..<15 where notified().isEmpty { await settle() }
        XCTAssertEqual(notified(), ["desk"], "still waiting after the reminder delay: probably another session")
    }

    func testSessionInFrontAnsweredBeforeTheReminderNeverNotifies() async {
        let box = Box()
        let (attention, notified) = watcher(box, frontmost: "com.anthropic.claudefordesktop")
        await attention.check()
        box.sessions = [session("desk", surface: .claudeDesktop)]
        await attention.check()
        await settle()
        box.sessions = []
        await settle()
        await settle()
        XCTAssertEqual(notified(), [])
    }

    func testTwoArrivalsCloseTogetherBothNotify() async {
        let box = Box()
        let (attention, _) = watcher(box)
        let bothArrived = expectation(description: "Both pending sessions notify")
        var reported: [String] = []
        attention.onNewAttention = { sessions in
            reported += sessions.map(\.sessionID)
            if reported.count >= 2 { bothArrived.fulfill() }
        }
        defer { attention.stop() }
        await attention.check()
        box.sessions = [session("a")]
        await attention.check()
        box.sessions = [session("a"), session("b")]
        await attention.check()
        await fulfillment(of: [bothArrived], timeout: 5)
        XCTAssertEqual(reported.sorted(), ["a", "b"])
    }

    func testInFrontRules() {
        let kitty = session("k", surface: .kitty, kitty: 3, focused: true)
        XCTAssertTrue(QuickPanelSessionAttention.isInFront(kitty, frontmost: "net.kovidgoyal.kitty"))
        XCTAssertFalse(QuickPanelSessionAttention.isInFront(kitty, frontmost: "com.apple.Safari"))
        let other = session("o", surface: .kitty, kitty: 4, focused: false)
        XCTAssertFalse(QuickPanelSessionAttention.isInFront(other, frontmost: "net.kovidgoyal.kitty"))
        XCTAssertTrue(
            QuickPanelSessionAttention.isInFront(session("r", surface: .rex), frontmost: "com.superlogical.rex"))
        XCTAssertFalse(QuickPanelSessionAttention.isInFront(session("t"), frontmost: nil))
    }

    func testAttentionRowsSkipWindowsSketchyBarListsAndUseLiveLocation() {
        let waiting = [session("a"), session("b")]
        var live = session("a", surface: .kitty, kitty: 9)
        live.title = "fix tests"
        let snapshot = AgentSessionsSnapshot(
            sessions: [live, session("b", surface: .kitty, kitty: 5)], usage: [:], storeStatus: .available,
            kittyAvailable: true, takenMs: 0)
        let rows = QuickPanelAgentSessionRows.attentionRows(
            waiting, live: snapshot, excludingKittyWindows: [5], home: "/Users/me")
        XCTAssertEqual(rows.map(\.id), ["attention-session:claude:a"])
        XCTAssertEqual(rows.first?.title, "fix tests", "the Attention · Claude Code group names the agent")
        XCTAssertEqual(rows.first?.detail, "/w · Kitty 9", "no directory subheading here, so the folder stays")
        XCTAssertEqual(rows.first?.section, "")
        XCTAssertEqual(rows.first?.action, .focusAgent(9))
        XCTAssertEqual(rows.first?.badge, "needs you: permission")
    }

    func testCoverageNamesAgentsThatCannotAskForAttention() {
        func kitty(_ window: UInt64, _ badge: String, _ status: String) -> QuickPanelDataRow {
            var row = QuickPanelDataRow(
                id: "agent:\(window)", title: "t", detail: "", group: "Agents", action: .focusAgent(window))
            row.badge = badge
            row.status = status
            return row
        }
        let snapshot = AgentSessionsSnapshot(
            sessions: [session("a", surface: .kitty, kitty: 43)], usage: [:], storeStatus: .available,
            kittyAvailable: true, takenMs: 0)
        let rows = QuickPanelAgentSessionRows.attentionCoverage(
            snapshot: snapshot,
            kittyRows: [kitty(43, "CC", "unknown"), kitty(37, "Pi", "unknown"), kitty(12, "OC", "idle")])
        XCTAssertEqual(rows.map(\.title), ["Pi in Kitty 37 can't ask for attention yet"])
        XCTAssertEqual(rows.first?.action, .focusAgent(37))
    }
}
