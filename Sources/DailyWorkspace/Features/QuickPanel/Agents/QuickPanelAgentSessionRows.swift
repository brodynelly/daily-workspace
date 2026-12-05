import AgentSessionsCore
import Foundation

/// Turns merged agent sessions into panel rows. Pure, so the mapping is tested without the panel.
enum QuickPanelAgentSessionRows {
    static let group = "Agents"

    /// Sessions from the store and Claude's registry, then any Kitty agent tab no session claims
    /// (an agent without a hook yet): those keep their Kitty-derived status, or "not reporting".
    static func rows(
        snapshot: AgentSessionsSnapshot?, kittyRows: [QuickPanelDataRow], home: String
    ) -> [QuickPanelDataRow] {
        guard let snapshot else { return kittyRows }
        var rows = snapshot.sessions.map { row(for: $0, usage: snapshot.usage[$0.id], home: home) }
        let claimed = Set(snapshot.sessions.compactMap(\.location.kittyWindowID))
        for kitty in kittyRows {
            guard case .focusAgent(let window)? = kitty.action else {
                if !kitty.id.hasPrefix("unavailable:") { rows.append(kitty) }
                continue
            }
            guard !claimed.contains(window) else { continue }
            let status = kitty.status.isEmpty || kitty.status == "unknown" ? "not reporting" : kitty.status
            var row = QuickPanelDataRow(
                id: kitty.id, title: kitty.badge.isEmpty ? kitty.title : "\(kitty.badge) · \(kitty.title)",
                detail: kitty.detail.isEmpty ? "Kitty \(window)" : "\(kitty.detail) · Kitty \(window)", group: group,
                badge: status == "attention" ? "needs you" : status, action: kitty.action)
            row.status = status
            row.path = kitty.path
            rows.append(row)
        }
        if let notice = storeNotice(snapshot.storeStatus) { rows.append(notice) }
        return rows
    }

    static func row(for session: MergedSession, usage: SessionUsage?, home: String) -> QuickPanelDataRow {
        let name = session.title ?? session.cwd.map { URL(fileURLWithPath: $0).lastPathComponent }
        var detail = [short(session.cwd ?? "", home: home), surfaceLabel(session)].filter { !$0.isEmpty }
        if let usage {
            detail.append(
                tokens(usage.tokens.total) + (usage.knownUSD > 0 ? " " + usd(usage.knownUSD, usage.hasEstimate) : ""))
        }
        var row = QuickPanelDataRow(
            id: "agent-session:\(session.id)",
            title: "\(session.agent.shortLabel) · \(name ?? String(session.sessionID.prefix(8)))",
            detail: detail.joined(separator: " · "), group: group, badge: badge(session),
            action: goTo(session))
        row.status = session.state.rawValue
        row.path = session.cwd ?? ""
        row.keywords = [session.agent.label, session.model ?? "", session.surface.rawValue, session.sessionID]
            .joined(separator: " ")
        return row
    }

    static func badge(_ session: MergedSession) -> String {
        switch session.state {
        case .attention: "needs you" + (session.reason.map { ": \($0)" } ?? "")
        case .inactive: "no live status"
        case .stale: "stale"
        default: session.state.rawValue
        }
    }

    static func surfaceLabel(_ session: MergedSession) -> String {
        if let window = session.location.kittyWindowID { return "Kitty \(window)" + ambiguity(session) }
        switch session.surface {
        case .rex: return "Rex" + ambiguity(session)
        case .tmux: return "tmux"
        case .claudeDesktop: return "Claude app"
        case .codexDesktop: return "Codex app"
        case .headless: return "headless"
        case .terminal: return "terminal"
        case .kitty: return "Kitty"
        case .unknown: return ""
        }
    }

    private static func ambiguity(_ session: MergedSession) -> String {
        session.location.ambiguous ? "?" : ""
    }

    /// The surface's own way to bring the session forward; nil when there is none.
    static func goTo(_ session: MergedSession) -> QuickPanelDataAction? {
        if let window = session.location.kittyWindowID, !session.location.ambiguous { return .focusAgent(window) }
        switch session.surface {
        case .claudeDesktop: return .activateApplication("com.anthropic.claudefordesktop")
        case .codexDesktop: return .activateApplication("com.openai.codex")
        case .rex: return .activateApplication(QuickPanelRex.bundleID)
        default: return nil
        }
    }

    static func storeNotice(_ status: AgentStoreStatus) -> QuickPanelDataRow? {
        let reason: String
        switch status {
        case .available: return nil
        case .uninitialized: reason = "Usage store not set up yet: run `agentctl scan` (Claude sessions still show)"
        case .unsupported(let detail): reason = "Usage store is newer than this app: \(detail)"
        case .unsafe(let detail): reason = "Usage store refused: \(detail)"
        case .failed(let detail): reason = "Usage store unreadable: \(detail)"
        }
        return .init(id: "agent-sessions:store", title: "Agent sessions store", detail: reason, group: group)
    }

    // MARK: Usage view

    static func usageRows(_ result: Result<QuickPanelUsageSnapshot, AgentStoreReadError>?) -> [QuickPanelDataRow] {
        guard let result else {
            return [.init(id: "usage:loading", title: "Loading usage", detail: "agentctl store", group: "Usage")]
        }
        let usage: QuickPanelUsageSnapshot
        switch result {
        case .success(let value): usage = value
        case .failure(let error):
            return storeNotice(AgentStoreStatus.from(error)).map { [$0] } ?? []
        }
        var rows: [QuickPanelDataRow] = []
        for (label, summary) in [("Today", usage.today), ("Last 7 days", usage.week), ("Last 30 days", usage.month)] {
            rows.append(totalRow(label: label, summary: summary))
        }
        rows += usage.week.byModel.prefix(12).map { group in
            QuickPanelDataRow(
                id: "usage:model:\(group.agent.rawValue):\(group.model)",
                title: "\(group.agent.shortLabel) · \(group.model)", detail: breakdown(group.totals.tokens),
                group: "Last 7 days by model", badge: cost(group.totals))
        }
        rows += usage.rateLimits.map(limitRow)
        rows.append(
            .init(
                id: "usage:prices", title: "Prices as of \(PriceTable.asOf)",
                detail: "~ marks API-equivalent estimates; Pi, omp and OpenCode record their own cost",
                group: "Notes"))
        return rows
    }

    private static func totalRow(label: String, summary: UsageSummary) -> QuickPanelDataRow {
        let agents = summary.byAgent.sorted { $0.value.tokens.total > $1.value.tokens.total }
            .map { "\($0.key.shortLabel) \(tokens($0.value.tokens.total))" }
        return .init(
            id: "usage:total:\(label)", title: "\(label): \(tokens(summary.totals.tokens.total)) tokens",
            detail: agents.joined(separator: " · "), group: "Totals", badge: cost(summary.totals))
    }

    private static func limitRow(_ limit: RateLimitSnapshot) -> QuickPanelDataRow {
        let used = limit.usedFraction.map { String(format: "%.0f%% used", $0 * 100) } ?? "usage unknown"
        var parts = [used]
        if let minutes = limit.windowMinutes {
            parts.append(minutes >= 1440 ? "\(minutes / 1440)d window" : "\(minutes / 60)h window")
        }
        if let resets = limit.resetsAtMs {
            let date = Date(timeIntervalSince1970: Double(resets) / 1000)
            parts.append("resets " + date.formatted(date: .abbreviated, time: .shortened))
        }
        return .init(
            id: "usage:limit:\(limit.agent.rawValue):\(limit.limitID):\(limit.window)",
            title: "\(limit.agent.label) \(limit.plan.map { "\($0) " } ?? "")\(limit.window) limit",
            detail: parts.joined(separator: " · "), group: "Rate limits", badge: used)
    }

    static func breakdown(_ usage: TokenUsage) -> String {
        "in \(tokens(usage.input)) · cache \(tokens(usage.cacheRead)) read / "
            + "\(tokens(usage.cacheWriteShort + usage.cacheWriteLong)) write · out \(tokens(usage.output))"
    }

    static func cost(_ totals: UsageTotals) -> String {
        var text =
            totals.knownUSD > 0 || totals.unpricedResponses == 0 ? usd(totals.knownUSD, totals.estimatedUSD > 0) : "—"
        if totals.unpricedResponses > 0, totals.knownUSD > 0 { text += "+" }
        return text
    }

    static func tokens(_ count: Int64) -> String {
        switch count {
        case 1_000_000_000...: String(format: "%.1fB", Double(count) / 1e9)
        case 1_000_000...: String(format: "%.1fM", Double(count) / 1e6)
        case 1000...: String(format: "%.1fK", Double(count) / 1e3)
        default: String(count)
        }
    }

    static func usd(_ amount: Double, _ estimated: Bool) -> String {
        (estimated ? "~" : "") + String(format: "$%.2f", amount)
    }

    static func short(_ path: String, home: String) -> String {
        path == home ? "~" : path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }
}

extension AgentStoreStatus {
    static func from(_ error: AgentStoreReadError) -> AgentStoreStatus {
        switch error {
        case .uninitialized: .uninitialized
        case .unsupported(let detail): .unsupported(detail)
        case .unsafe(let detail): .unsafe(detail)
        case .failed(let detail): .failed(detail)
        }
    }
}

extension QuickPanelDataRow {
    var isAgentOrRun: Bool {
        nativeRunID != nil || id.hasPrefix("agent-session:") || id.hasPrefix("agent:")
    }
}
