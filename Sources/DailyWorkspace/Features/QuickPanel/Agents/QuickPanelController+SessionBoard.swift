import AgentSessionsCore
import AppKit
import Foundation

/// The agent session board: Return (or `l`, or a click) on an agent session row opens an in-panel page
/// with everything known about that session; ⌘↵ keeps the row's own action (go to the session).
/// Esc or `h` goes back.
extension QuickPanelController {
    static let sessionRowPrefix = "agent-session:"

    /// Opens the board for an agent session row; returns false for any other row.
    func openSessionBoardIfSession(_ row: QuickPanelDataRow, alternate: Bool, remove: Bool) -> Bool {
        if sessionPage != nil, workspacePath == nil, !alternate, !remove, activateBoardRow(row) { return true }
        guard !alternate, !remove, sessionPage == nil, workspacePath == nil,
            row.id.hasPrefix(Self.sessionRowPrefix)
        else { return false }
        openSessionBoard(String(row.id.dropFirst(Self.sessionRowPrefix.count)))
        return true
    }

    func openSessionBoard(_ id: String) {
        guard let session = agentSessions.session(id: id) else { return }
        navigationHistory.append(
            .init(route: currentRoute, shortcutTool: shortcutTool, workspacePath: workspacePath, sessionPage: nil))
        sessionPage = id
        query = ""
        selectedIndex = 0
        updateRows()
        Task {
            await agentSessions.openBoard(session)
            guard sessionPage == id else { return }
            updateRows()
        }
    }

    /// Back-navigation and route changes land here: reopen the board that was open, or close it.
    func restoreSessionPage(_ id: String?) {
        sessionPage = id
        guard let id, let session = agentSessions.session(id: id) else {
            agentSessions.closeBoard()
            return
        }
        Task {
            await agentSessions.openBoard(session)
            guard sessionPage == id else { return }
            updateRows()
        }
    }

    /// The board's action rows: shown under its statistics and driven by the usual keys.
    func sessionBoardRows() -> [QuickPanelDataRow] {
        guard let id = sessionPage, let session = agentSessions.session(id: id) ?? boardSession else {
            return [.init(id: "board:gone", title: "This session is no longer listed", detail: "", group: "Session")]
        }
        var rows: [QuickPanelDataRow] = []
        if let action = QuickPanelAgentSessionRows.goTo(session) {
            rows.append(
                .init(
                    id: "board:go", title: "Go to this session",
                    detail: QuickPanelAgentSessionRows.surfaceLabel(session), group: "Session", keys: "↵ ⌘↵",
                    action: action))
        }
        if let cwd = session.cwd {
            var row = QuickPanelDataRow(
                id: "board:workspace", title: "Open workspace page", detail: shortPath(cwd), group: "Session")
            row.path = cwd
            // Only when the folder still exists; the workspace page reads it.
            if workspaceDetailPath(for: row) != nil { rows.append(row) }
        }
        rows.append(.init(id: "board:copy", title: "Copy session id", detail: session.sessionID, group: "Session"))
        if let transcript = boardTranscript {
            rows.append(
                .init(
                    id: "board:transcript", title: "Reveal transcript in Finder", detail: shortPath(transcript),
                    group: "Session"))
        }
        return rows.map { row in
            var copy = row
            copy.alternate = QuickPanelAgentSessionRows.goTo(session)
            return copy
        }
    }

    private var boardData: QuickPanelSessionBoardData? {
        if case .success(let data)? = agentSessions.board { return data }
        return nil
    }

    private var boardSession: MergedSession? { boardData?.session }
    private var boardTranscript: String? { boardData?.stored?.transcriptPath }

    /// Board-local actions; "Go to" runs through the row's own action like any other row.
    private func activateBoardRow(_ row: QuickPanelDataRow) -> Bool {
        switch row.id {
        case "board:workspace":
            guard let path = workspaceDetailPath(for: row) else { return true }
            openWorkspaceDetail(for: row, path: path)
        case "board:copy":
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(row.detail, forType: .string)
            showToast("Copied session id")
        case "board:transcript":
            guard let path = boardTranscript else { return true }
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
        default:
            return false
        }
        return true
    }

    var sessionBoardHints: [(String, String)]? {
        guard sessionPage != nil, workspacePath == nil else { return nil }
        return [
            ("j/k", "Move"), ("↵", "Run"), ("⌘↵", "Go to session"), ("h", "Back"), ("r", "Refresh"),
            ("⌘K", "Commands"), ("q", "Hide"),
        ]
    }

    /// Attention from agent sessions: notified from launch, opening the panel on Attention.
    func configureSessionAttention() {
        sessionAttention.stop()
        sessionAttention.onNewAttention = { [weak self] sessions in
            guard let self else { return }
            Log.agents.info(
                "attention: \(sessions.count, privacy: .public) session(s) need you; panel visible \(self.isVisible, privacy: .public)"
            )
            guard !self.isVisible else { return }
            self.show(.attention)
        }
        sessionAttention.onChange = { [weak self] in
            guard let self, self.isVisible else { return }
            if self.currentRoute == .attention { self.updateRows() } else { self.objectWillChange.send() }
        }
        sessionAttention.start()
    }
}
