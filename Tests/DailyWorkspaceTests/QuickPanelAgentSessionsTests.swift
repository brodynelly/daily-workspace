import AgentSessionsCore
import XCTest

@testable import DailyWorkspace

final class QuickPanelAgentSessionsTests: XCTestCase {
    private func session(
        _ agent: AgentKind = .claude, id: String = "s1", state: LiveState = .running, surface: Surface = .terminal,
        kitty: UInt64? = nil, ambiguous: Bool = false, cwd: String? = "/Users/me/github/app"
    ) -> MergedSession {
        var location = SessionLocation()
        location.kittyWindowID = kitty
        location.ambiguous = ambiguous
        return MergedSession(
            agent: agent, sessionID: id, state: state, reason: state == .attention ? "permission" : nil,
            nativeState: nil, surface: surface, location: location, cwd: cwd, model: "claude-opus-5-5",
            origin: "cli", pid: 42, startedMs: 0, lastActivityMs: 0, stateSource: "registry", title: nil)
    }

    private func snapshot(_ sessions: [MergedSession], status: AgentStoreStatus = .available) -> AgentSessionsSnapshot {
        AgentSessionsSnapshot(sessions: sessions, usage: [:], storeStatus: status, kittyAvailable: true, takenMs: 0)
    }

    private func kittyRow(window: UInt64, status: String, path: String = "") -> QuickPanelDataRow {
        var row = QuickPanelDataRow(
            id: "agent:\(window)", title: "pi", detail: "~/w", group: "Agents", action: .focusAgent(window))
        row.badge = "Pi"
        row.status = status
        row.keys = status
        row.path = path
        return row
    }

    func testSessionRowsCarryStateLocationAndGoTo() {
        let rows = QuickPanelAgentSessionRows.rows(
            snapshot: snapshot([session(state: .attention, kitty: 7)]), kittyRows: [], home: "/Users/me")
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(
            rows[0].title, "Claude Code",
            "an untitled session is named by its agent, not by the folder its heading names")
        XCTAssertEqual(rows[0].badge, "needs you: permission")
        XCTAssertEqual(rows[0].status, "attention")
        XCTAssertEqual(rows[0].detail, "Kitty 7", "one subtitle: the surface, no path and no usage")
        XCTAssertEqual(rows[0].action, .focusAgent(7))
        XCTAssertEqual(rows[0].path, "/Users/me/github/app")
        XCTAssertEqual(rows[0].section, "app")
        XCTAssertEqual(rows[0].sectionDetail, "~/github")
    }

    func testGoToUsesEachSurfacesOwnAction() {
        XCTAssertEqual(
            QuickPanelAgentSessionRows.goTo(session(surface: .claudeDesktop)),
            .activateApplication("com.anthropic.claudefordesktop"))
        XCTAssertEqual(
            QuickPanelAgentSessionRows.goTo(session(.codex, surface: .codexDesktop)),
            .activateApplication("com.openai.codex"))
        XCTAssertEqual(
            QuickPanelAgentSessionRows.goTo(session(surface: .rex)), .activateApplication("com.superlogical.rex"))
        XCTAssertNil(QuickPanelAgentSessionRows.goTo(session(surface: .terminal)))
        // A shared server's window may not be this session's, so it is never focused blindly.
        XCTAssertNil(QuickPanelAgentSessionRows.goTo(session(.codex, surface: .kitty, kitty: 9, ambiguous: true)))
    }

    func testKittyTabsNoSessionClaimsStayVisibleAsNotReporting() {
        let rows = QuickPanelAgentSessionRows.rows(
            snapshot: snapshot([session(kitty: 7)]),
            kittyRows: [kittyRow(window: 7, status: "unknown"), kittyRow(window: 8, status: "unknown")],
            home: "/Users/me")
        XCTAssertEqual(rows.map(\.id), ["agent-session:claude:s1", "agent:8"])
        XCTAssertEqual(rows[1].badge, "not reporting")
        XCTAssertEqual(rows[1].keys, "")
        XCTAssertEqual(rows[1].title, "pi", "no Kitty badge prefix")
        XCTAssertEqual(rows[1].detail, "Kitty 8")
        XCTAssertTrue(rows[1].keywords.contains("Pi"), "the agent's kind stays searchable")
        XCTAssertEqual(rows[1].action, .focusAgent(8))
    }

    func testKittyReportedStatusIsKept() {
        let rows = QuickPanelAgentSessionRows.rows(
            snapshot: snapshot([]), kittyRows: [kittyRow(window: 3, status: "attention")], home: "/Users/me")
        XCTAssertEqual(rows.first?.badge, "needs you")
        XCTAssertEqual(rows.first?.status, "attention")
    }

    func testMissingStoreIsShownDistinctlyNotAsEmpty() {
        let rows = QuickPanelAgentSessionRows.rows(
            snapshot: snapshot([session()], status: .uninitialized), kittyRows: [], home: "/Users/me")
        XCTAssertEqual(rows.first?.id, "agent-sessions:store", "notices lead, above the directory subheadings")
        XCTAssertEqual(rows.first?.section, "")
        XCTAssertTrue(rows.first?.detail.contains("agentctl scan") == true)
        XCTAssertNil(QuickPanelAgentSessionRows.storeNotice(.available))
        XCTAssertNotNil(QuickPanelAgentSessionRows.storeNotice(.unsafe("owned by another user")))
    }

    func testWithoutASnapshotKittyRowsKeepTheirStatusUnderTheirDirectory() {
        let kitty = kittyRow(window: 1, status: "running", path: "/Users/me/github/app")
        let unavailable = QuickPanelDataRow.unavailable("Agents", "Kitty helper unavailable")
        let rows = QuickPanelAgentSessionRows.rows(snapshot: nil, kittyRows: [kitty, unavailable], home: "/Users/me")
        XCTAssertEqual(rows.map(\.id), ["unavailable:Agents", "agent:1"])
        XCTAssertEqual(rows[1].title, "pi")
        XCTAssertEqual(rows[1].status, "running", "nothing says yet whether it reports, so Kitty's status stands")
        XCTAssertEqual(rows[1].section, "app")
        XCTAssertEqual(rows[1].action, .focusAgent(1))
    }

    func testUsageRowsShowTotalsLimitsAndPriceDate() {
        let record = UsageRecord(
            agent: .claude, responseKey: "msg:1", sessionID: "s1", model: "claude-opus-5-5",
            timestampMs: Clock.nowMilliseconds(), usage: TokenUsage(input: 1_000_000, output: 1_000_000))
        let summary = UsageSummary.build([record], fromMs: 0, toMs: .max)
        let limit = RateLimitSnapshot(
            agent: .codex, limitID: "codex", window: "primary", observedMs: 0, usedFraction: 0.25,
            windowMinutes: 300, resetsAtMs: nil, plan: "pro")
        let rows = QuickPanelAgentSessionRows.usageRows(
            .success(.init(today: summary, week: summary, month: summary, rateLimits: [limit], takenMs: 0)))
        XCTAssertEqual(rows.first?.title, "Today: 2.0M tokens")
        XCTAssertEqual(rows.first?.badge, "~$24.00")
        XCTAssertTrue(rows.contains { $0.group == "Rate limits" && $0.badge == "25% used" })
        XCTAssertEqual(rows.last?.title, "Prices as of \(PriceTable.asOf)")
        XCTAssertEqual(QuickPanelAgentSessionRows.usageRows(.failure(.uninitialized)).first?.id, "agent-sessions:store")
        XCTAssertEqual(QuickPanelAgentSessionRows.usageRows(nil).first?.id, "usage:loading")
    }

    func testUnpricedUsageIsNeverShownAsZeroDollars() {
        var totals = UsageTotals()
        totals.unpricedResponses = 2
        XCTAssertEqual(QuickPanelAgentSessionRows.cost(totals), "—")
        totals.estimatedUSD = 1.5
        XCTAssertEqual(QuickPanelAgentSessionRows.cost(totals), "~$1.50+")
    }

    @MainActor
    func testRefreshKeepsOnlyTheNewestResult() async {
        let paths = AgentPaths(home: URL(fileURLWithPath: "/nonexistent"))
        let calls = Counter()
        let sessions = QuickPanelAgentSessions(
            paths: paths,
            load: { _ in
                let call = calls.next()
                if call == 1 { Thread.sleep(forTimeInterval: 0.2) }
                return AgentSessionsSnapshot(
                    sessions: [], usage: [:], storeStatus: call == 1 ? .uninitialized : .available,
                    kittyAvailable: false, takenMs: Int64(call))
            },
            loadUsage: { _ in .failure(.uninitialized) })
        async let first: Void = sessions.refresh()
        try? await Task.sleep(nanoseconds: 50_000_000)
        await sessions.refresh()
        await first
        XCTAssertEqual(sessions.snapshot?.takenMs, 2)
    }
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0

    func next() -> Int {
        lock.lock()
        defer { lock.unlock() }
        value += 1
        return value
    }
}
