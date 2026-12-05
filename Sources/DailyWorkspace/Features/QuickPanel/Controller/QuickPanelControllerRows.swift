import DailyCore
import Foundation

extension QuickPanelController {
    func updateRows() {
        let previous = rows.indices.contains(selectedIndex) ? rows[selectedIndex].id : nil
        attentionIdentities = [:]
        let source = sourceRows()
        let filter = QuickPanelSearch.Query(query)
        // An empty query matches every row; skip building and folding a search row for each one.
        if filter.isEmpty {
            rows = source
        } else {
            rows = source.filter { row in
                filter.matches(
                    .init(
                        title: row.title, detail: row.detail, group: row.group,
                        badge: row.badge, keys: row.keys, keywords: row.keywords,
                        keyNames: row.keyNames))
            }
        }
        if !query.isEmpty, let typed = quickPanelTypedDirectoryRow(query, for: currentRoute) {
            rows.append(typed)
        }
        let retained = previous.flatMap { id in rows.firstIndex(where: { $0.id == id }) }
        if retained == nil { attentionPreview = nil }
        selectedIndex = retained ?? 0
        // The attention watcher can open the panel without a keyboard selection event.
        // Populate the selected row's preview once the panel is visible, not at startup.
        if isVisible, currentRoute == .attention, attentionPreview == nil {
            select(selectedIndex)
        }
    }
    private func sourceRows() -> [QuickPanelDataRow] {
        if let rows = agentRouteRows() { return rows }
        switch currentRoute {

        case .attention:
            return attentionRows()
        case .monitor:
            return monitor.processRows
        case .daily:
            return daily.rows
        case .system:
            return QuickPanelSystemAction.allCases.map { action in
                .init(id: "system:\(action.rawValue)", title: action.title, detail: action.detail, group: "System")
            }
        case .music:
            return (music.selectedPlaylist?.tracks ?? []).map { track in
                .init(
                    id: "music:\(track.id)", title: track.name, detail: "\(track.artist) · \(track.album)",
                    group: "Music", badge: track.timeLabel, musicArtist: track.artist, musicAlbum: track.album)
            }
        case .calendar:
            guard case .some(.agenda(let events, _)) = calendarSnapshot else { return [] }
            return events.map { event in
                .init(
                    id: "calendar:\(event.id)", title: event.title,
                    detail: event.isAllDay ? "All day" : event.start.formatted(date: .omitted, time: .shortened),
                    group: "Apple Calendar")
            }
        default:
            if workspacePath != nil { return workspaceRows }
            return query.isEmpty
                ? dataProvider.snapshot.rows(for: currentRoute, shortcutTool: shortcutTool)
                : dataProvider.snapshot.searchRows(for: currentRoute, shortcutTool: shortcutTool)
        }
    }

    /// Routes that show agent sessions; nil for every other route.
    private func agentRouteRows() -> [QuickPanelDataRow]? {
        if sessionPage != nil, workspacePath == nil { return sessionBoardRows() }
        switch currentRoute {
        case .agents:
            return agentRows() + nativeRunRows()
        case .home where workspacePath == nil:
            let snapshot = dataProvider.snapshot
            if query.isEmpty { return agentRows() + snapshot.sessions + snapshot.desktop }
            return agentRows() + snapshot.searchRows(for: .home).filter { $0.group != "Agents" }
        case .usage:
            return QuickPanelAgentSessionRows.usageRows(agentSessions.usage)
        default:
            return nil
        }
    }

    /// The headings above the row at `index` in a result list; the list draws them and paging steps over them.
    /// Home shares one list between sources, so a grouped source shows its own heading above its subheadings there.
    func resultHeadings(in rows: [QuickPanelDataRow], at index: Int) -> [QuickPanelListSections.Heading] {
        QuickPanelListSections.headings(
            in: rows, at: index, nested: currentRoute == .home && workspacePath == nil && sessionPage == nil,
            sourceKey: { resultSectionKey(for: $0) })
    }

    /// Every agent session (store, Claude registry) plus Kitty agent tabs no session claims, by directory.
    func agentRows() -> [QuickPanelDataRow] {
        QuickPanelAgentSessionRows.rows(
            snapshot: agentSessions.snapshot, kittyRows: dataProvider.snapshot.agents,
            home: dataProvider.home.path)
    }

    private func nativeRunRows() -> [QuickPanelDataRow] {
        guard let model else { return [] }
        let work = model.luunaWork
        guard let binding = work.observedProjectBinding else {
            let reason = LuunaStatusWords.describe(work.runs.state, origin: model.luuna.origin)
            return [
                .init(
                    id: "luuna:binding", title: "Luuna runs not selected",
                    detail: work.runs.state == .unauthorized
                        ? reason.text : "Select a project bound to this runtime in Projects",
                    group: "Luuna runs")
            ]
        }
        let words = LuunaStatusWords.describe(work.runs.state, origin: model.luuna.origin)
        let rows = (work.runs.value ?? []).map { run in
            QuickPanelDataRow(
                id: "luuna:run:\(binding.projectID):\(run.id)", title: run.id,
                detail: "Project \(binding.projectID) · run state \(run.state.rawValue)"
                    + (work.runs.isShowingRetainedValue ? " · stale" : ""),
                group: "Luuna runs", badge: run.state.rawValue, nativeRunID: run.id,
                status: run.state.rawValue)
        }
        if !work.runs.state.isSuccess || rows.isEmpty {
            return rows + [
                .init(
                    id: "luuna:runs:state", title: "Luuna runs: \(words.text)",
                    detail: "Project \(binding.projectID)", group: "Luuna runs")
            ]
        }
        return rows
    }

    private var waitingSessionRows: [QuickPanelDataRow] {
        QuickPanelAgentSessionRows.attentionRows(
            sessionAttention.sessions, live: agentSessions.snapshot,
            excludingKittyWindows: Set(attention.rows.map(\.agent.id)),
            home: dataProvider.home.path)
    }

    var waitingCount: Int { attention.rows.count + waitingSessionRows.count }

    private func attentionRows() -> [QuickPanelDataRow] {
        let source: [QuickPanelDataRow] = attention.rows.map { item in
            let agent = item.agent
            let id =
                "attention:\(agent.id):\(agent.generation):\(agent.instance.utf8.count):"
                + "\(agent.instance):\(agent.reason)"
            attentionIdentities[id] = item.id
            return .init(
                id: id, title: item.agent.displayTitle, detail: item.agent.cwd,
                group: "Attention · \(item.agent.kindLabel)", badge: item.agent.reason,
                status: item.agent.status)
        }
        // Agent sessions asking for you, minus any Kitty window SketchyBar already lists (it has a preview).
        let sessions = waitingSessionRows
        let coverage = QuickPanelAgentSessionRows.attentionCoverage(
            snapshot: agentSessions.snapshot, kittyRows: dataProvider.snapshot.agents)
        guard source.isEmpty, sessions.isEmpty else { return source + sessions + coverage }
        let message: String
        switch attention.sourceState {
        case .notRead: message = "Loading attention inventory"
        case .missing, .unavailable, .invalid, .empty, .populated: message = "No agents asking for attention"
        }
        let sketchyBar =
            attention.sourceState == .missing || attention.sourceState == .unavailable
                || attention.sourceState == .invalid ? "OpenCode via SketchyBar unreadable" : "OpenCode via SketchyBar"
        return [
            .init(
                id: "attention-status", title: message,
                detail: "Watching Claude sessions (live) and \(sketchyBar)", group: "Attention")
        ] + coverage
    }

}
