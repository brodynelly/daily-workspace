import AgentSessionsCore
import XCTest

@testable import DailyWorkspace

@MainActor
final class QuickPanelSessionBoardTests: XCTestCase {
    private func session(
        _ id: String = "s1", state: LiveState = .running, surface: Surface = .terminal, kitty: UInt64? = nil,
        cwd: String? = nil, reason: String? = nil
    ) -> MergedSession {
        var location = SessionLocation()
        location.kittyWindowID = kitty
        return MergedSession(
            agent: .claude, sessionID: id, state: state, reason: reason, nativeState: "busy", surface: surface,
            location: location, cwd: cwd, model: "claude-opus-5-5", origin: "cli", pid: 42, startedMs: 0,
            lastActivityMs: 0, stateSource: "registry", title: nil)
    }

    private func panel(with sessions: [MergedSession]) -> QuickPanelController {
        let panel = QuickPanelController()
        panel.agentSessions.replaceSnapshot(
            AgentSessionsSnapshot(
                sessions: sessions, usage: [:], storeStatus: .available, kittyAvailable: true, takenMs: 0))
        return panel
    }

    private func select(_ id: String, in panel: QuickPanelController) throws {
        panel.select(try XCTUnwrap(panel.rows.firstIndex { $0.id == id }, "row \(id)"))
    }

    func testReturnOnASessionOpensItsBoardAndEscapeGoesBack() throws {
        let panel = panel(with: [session()])
        panel.navigate(to: .agents)
        try select("agent-session:claude:s1", in: panel)
        panel.activateSelected()
        XCTAssertEqual(panel.sessionPage, "claude:s1")
        XCTAssertEqual(panel.rows.map(\.id), ["board:copy"], "a terminal session with no folder has nothing else")
        panel.escape()
        XCTAssertNil(panel.sessionPage)
        XCTAssertEqual(panel.currentRoute, .agents)
        XCTAssertTrue(panel.rows.contains { $0.id == "agent-session:claude:s1" })
    }

    func testHomeReturnOpensTheBoardNotTheWorkspacePage() throws {
        let folder = FileManager.default.temporaryDirectory.standardizedFileURL.path
        let panel = panel(with: [session(cwd: folder)])
        panel.navigate(to: .home)
        try select("agent-session:claude:s1", in: panel)
        panel.activateSelected()
        XCTAssertEqual(panel.sessionPage, "claude:s1")
        XCTAssertNil(panel.workspacePath)
        XCTAssertEqual(panel.rows.map(\.id), ["board:workspace", "board:copy"])
    }

    func testBoardOffersGoToAndKeepsItOnCommandReturn() throws {
        let panel = panel(with: [session(surface: .claudeDesktop)])
        panel.navigate(to: .agents)
        try select("agent-session:claude:s1", in: panel)
        panel.activateSelected()
        let rows = panel.rows
        XCTAssertEqual(rows.first?.id, "board:go")
        XCTAssertEqual(rows.first?.action, .activateApplication("com.anthropic.claudefordesktop"))
        XCTAssertTrue(rows.allSatisfy { $0.alternate == .activateApplication("com.anthropic.claudefordesktop") })
    }

    func testChangingRouteClosesTheBoardAndBackReopensIt() throws {
        let panel = panel(with: [session()])
        panel.navigate(to: .agents)
        try select("agent-session:claude:s1", in: panel)
        panel.activateSelected()
        panel.navigate(to: .usage)
        XCTAssertNil(panel.sessionPage)
        panel.escape()
        XCTAssertEqual(panel.sessionPage, "claude:s1")
        XCTAssertEqual(panel.currentRoute, .agents)
    }

    func testBoardHintsReplaceTheFooterWhileOpen() throws {
        let panel = panel(with: [session()])
        panel.navigate(to: .agents)
        try select("agent-session:claude:s1", in: panel)
        panel.activateSelected()
        XCTAssertTrue(panel.vimHints.contains { $0.1 == "Go to session" })
    }

    func testFormattingForTheBoard() {
        XCTAssertEqual(QuickPanelBoardFormat.duration(59_000), "59s")
        XCTAssertEqual(QuickPanelBoardFormat.duration(3_900_000), "1h 5m")
        XCTAssertEqual(QuickPanelBoardFormat.duration(90_000_000), "1d 1h")
        XCTAssertEqual(QuickPanelBoardFormat.percent(0.0004), "<0.1%")
        XCTAssertEqual(QuickPanelBoardFormat.percent(0.25), "25.0%")
        XCTAssertEqual(
            QuickPanelBoardFormat.stateSource(session()), "Claude's live session registry (busy)")
        var logOnly = session()
        logOnly.stateSource = "log"
        XCTAssertEqual(QuickPanelBoardFormat.stateSource(logOnly), "its log only: no live status reported")
    }

    func testDetailsListTranscriptAndLimits() {
        var stored = StoredSession(agent: .claude, sessionID: "s1")
        stored.transcriptPath = "/tmp/t.jsonl"
        let limit = RateLimitSnapshot(
            agent: .claude, limitID: "five_hour", window: "primary", observedMs: 0, usedFraction: 0.5,
            windowMinutes: 300, resetsAtMs: nil, plan: "max")
        let data = QuickPanelSessionBoardData(
            session: session(), stored: stored, statistics: SessionStatistics(), rateLimits: [limit],
            transcriptBytes: 2048, takenMs: 0)
        let details = Dictionary(QuickPanelBoardFormat.details(data), uniquingKeysWith: { first, _ in first })
        XCTAssertEqual(details["session"], "s1")
        XCTAssertEqual(details["process"], "pid 42")
        XCTAssertEqual(details["transcript"], "/tmp/t.jsonl · 2 KB")
        XCTAssertEqual(details["primary limit"], "five_hour max · 50.0% used")
    }
}
