import AgentSessionsCore
import Foundation

/// Turns merged agent sessions into panel rows. Pure, so the mapping is tested without the panel.
enum QuickPanelAgentSessionRows {
    static let group = "Agents"

    /// Sessions from the store and Claude's registry, then any Kitty agent tab no session claims
    /// (an agent without a hook yet): those keep their Kitty-derived status, or "not reporting".
    /// Sessions are listed under their directory's subheading (`ordered`); notices come first.
    static func rows(
        snapshot: AgentSessionsSnapshot?, kittyRows: [QuickPanelDataRow], home: String
    ) -> [QuickPanelDataRow] {
        guard let snapshot else {
            // Before the first snapshot nothing says which tabs report, so each keeps the status Kitty gave it.
            return ordered(kittyRows.map { kittyRow($0, status: $0.status, home: home) ?? $0 }, home: home)
        }
        var rows = snapshot.sessions.map { row(for: $0, home: home) }
        let claimed = Set(snapshot.sessions.compactMap(\.location.kittyWindowID))
        for kitty in kittyRows {
            guard case .focusAgent(let window)? = kitty.action else {
                if !kitty.id.hasPrefix("unavailable:") { rows.append(kitty) }
                continue
            }
            guard !claimed.contains(window) else { continue }
            let status = kitty.status.isEmpty || kitty.status == "unknown" ? "not reporting" : kitty.status
            if let row = kittyRow(kitty, status: status, home: home) { rows.append(row) }
        }
        if let notice = storeNotice(snapshot.storeStatus) { rows.append(notice) }
        return ordered(rows, home: home)
    }

    /// A row's title is the session's own, or for an untitled session (every store session, and some Claude ones)
    /// the agent's name alone: "Codex", never the folder its subheading already names. The agent, model and surface
    /// stay searchable in `keywords`. Its one subtitle is the worktree a folded directory came from, or else where the
    /// session runs. Usage is on the board.
    static func row(for session: MergedSession, home: String) -> QuickPanelDataRow {
        let cwd = session.cwd ?? ""
        let place = directory(for: cwd, home: home)
        let surface = surfaceLabel(session)
        var row = QuickPanelDataRow(
            id: "\(sessionRowPrefix)\(session.id)", title: title(of: session) ?? session.agent.label,
            detail: place.worktree ?? surface, group: group, badge: badge(session), action: goTo(session))
        row.status = session.state.rawValue
        row.path = cwd
        row.keywords = [
            session.agent.label, session.agent.shortLabel, session.model ?? "", session.surface.rawValue, surface,
            session.sessionID, short(cwd, home: home),
        ].joined(separator: " ")
        (row.section, row.sectionDetail) = (place.name, place.parent)
        return row
    }

    /// A Kitty agent tab as a session row; nil for a row that is not a Kitty agent tab.
    private static func kittyRow(_ kitty: QuickPanelDataRow, status: String, home: String) -> QuickPanelDataRow? {
        guard case .focusAgent(let window)? = kitty.action else { return nil }
        let place = directory(for: kitty.path, home: home)
        var row = QuickPanelDataRow(
            id: kitty.id, title: kitty.title, detail: place.worktree ?? "Kitty \(window)", group: group,
            badge: status == "attention" ? "needs you" : status, action: kitty.action)
        row.status = status
        row.path = kitty.path
        row.keywords = [kitty.badge, "Kitty \(window)", short(kitty.path, home: home)].joined(separator: " ")
        (row.section, row.sectionDetail) = (place.name, place.parent)
        return row
    }

    /// The session's own title, if it has one that isn't blank.
    static func title(of session: MergedSession) -> String? {
        guard let title = session.title, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        return title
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

/// Agent sessions by directory. A worktree folds into its repository, so one repository is one subheading however
/// many worktrees its agents run in.
extension QuickPanelAgentSessionRows {
    static let noDirectory = "No directory"
    static let sessionRowPrefix = "agent-session:"

    /// Where a session is listed.
    struct Directory: Equatable {
        /// The subheading: the directory's name (`daily-workspace`), `~` for home, or `noDirectory`.
        var name: String
        /// The short parent path (`~/github/misc`); empty for home, no directory, or a Codex worktree's repository
        /// until `ordered` finds it.
        var parent = ""
        /// The worktree's name, when the directory was a worktree folded into its repository.
        var worktree: String?
        /// A Codex worktree names its repository, not where the repository lives.
        var codex = false
    }

    /// `<repo>/.claude/worktrees/<name>[/...]` and `~/.codex/worktrees/<id>/<repo>[/...]` fold into `<repo>`; any
    /// other directory is listed as it is.
    static func directory(for cwd: String, home: String) -> Directory {
        var path = cwd
        while path.count > 1, path.hasSuffix("/") { path.removeLast() }
        guard !path.isEmpty else { return .init(name: noDirectory) }
        if path == "/" { return .init(name: "/") }
        if let marker = path.range(of: "/.claude/worktrees/"), marker.lowerBound > path.startIndex,
            let name = path[marker.upperBound...].split(separator: "/").first
        {
            var place = directory(for: String(path[..<marker.lowerBound]), home: home)
            place.worktree = String(name)
            return place
        }
        let codexRoot = home + "/.codex/worktrees/"
        if path.hasPrefix(codexRoot) {
            let parts = path.dropFirst(codexRoot.count).split(separator: "/")
            if parts.count >= 2 { return .init(name: String(parts[1]), worktree: String(parts[0]), codex: true) }
        }
        if path == home { return .init(name: "~") }
        return .init(
            name: lastComponent(path), parent: short((path as NSString).deletingLastPathComponent, home: home))
    }

    /// Notices first, then sessions by directory: names A to Z ignoring case, then `~`, then sessions without a
    /// directory. Inside a directory, sessions waiting on you, then running ones, then the rest, each by title.
    static func ordered(_ rows: [QuickPanelDataRow], home: String) -> [QuickPanelDataRow] {
        // A Codex worktree joins the listed repository of its name when exactly one is listed.
        var parents: [String: Set<String>] = [:]
        for row in rows where !row.section.isEmpty && !row.sectionDetail.isEmpty {
            parents[row.section, default: []].insert(row.sectionDetail)
        }
        let placed = distinguished(
            rows.map { row -> QuickPanelDataRow in
                guard !row.section.isEmpty, row.sectionDetail.isEmpty, directory(for: row.path, home: home).codex,
                    let known = parents[row.section], known.count == 1, let parent = known.first
                else { return row }
                var row = row
                row.sectionDetail = parent
                return row
            })
        // Compared field by field: place and status are single digits, so their text sorts as their number.
        func key(_ row: QuickPanelDataRow) -> [String] {
            let place = row.path.isEmpty ? 2 : row.section == "~" && row.sectionDetail.isEmpty ? 1 : 0
            let status = ["attention": 0, "running": 1][row.status] ?? 2
            return [
                "\(place)", row.section.lowercased(), row.section, row.sectionDetail, "\(status)",
                row.title.lowercased(),
                row.id,
            ]
        }
        let sessions = placed.filter { !$0.section.isEmpty }.sorted { key($0).lexicographicallyPrecedes(key($1)) }
        return placed.filter(\.section.isEmpty) + sessions
    }

    /// Rows that would read the same under one subheading (two untitled Codex sessions in a terminal) add what tells
    /// them apart to their subtitle: a session's short id (`terminal · 019a7f3e`), or a Kitty tab's window.
    private static func distinguished(_ rows: [QuickPanelDataRow]) -> [QuickPanelDataRow] {
        func readsAs(_ row: QuickPanelDataRow) -> [String] { [row.section, row.sectionDetail, row.title, row.detail] }
        var counts: [[String]: Int] = [:]
        for row in rows where !row.section.isEmpty { counts[readsAs(row), default: 0] += 1 }
        return rows.map { row in
            guard !row.section.isEmpty, counts[readsAs(row), default: 0] > 1 else { return row }
            let tag: String
            if row.id.hasPrefix(sessionRowPrefix) {
                // `agent-session:<agent>:<session id>`; agent names have no colon.
                let key = row.id.dropFirst(sessionRowPrefix.count)
                tag = String((key.split(separator: ":", maxSplits: 1).last ?? key).prefix(8))
            } else if case .focusAgent(let window)? = row.action {
                tag = "Kitty \(window)"
            } else {
                return row
            }
            guard !row.detail.hasSuffix(tag) else { return row }
            var row = row
            row.detail = row.detail.isEmpty ? tag : "\(row.detail) · \(tag)"
            return row
        }
    }

    static func lastComponent(_ path: String) -> String {
        (path as NSString).lastPathComponent
    }
}
