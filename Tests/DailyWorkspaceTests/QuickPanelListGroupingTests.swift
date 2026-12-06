import XCTest

@testable import AgentSessionsCore
@testable import DailyWorkspace

/// The launcher's lists grouped by directory: agent sessions under their repository (worktrees folded in), files and
/// projects under their folder, with headings, counts, paging and the footer following the groups.
@MainActor
final class QuickPanelListGroupingTests: XCTestCase {
    private let home = "/Users/me"

    private func session(
        _ id: String, agent: AgentKind = .claude, cwd: String?, state: LiveState = .idle, title: String? = nil,
        titled: Bool = true, surface: Surface = .terminal, kitty: UInt64? = nil
    ) -> MergedSession {
        var location = SessionLocation()
        location.kittyWindowID = kitty
        return MergedSession(
            agent: agent, sessionID: id, state: state, reason: nil, nativeState: nil, surface: surface,
            location: location, cwd: cwd, model: agent == .codex ? "gpt-5.5-codex" : "claude-opus-5-5",
            origin: "cli", pid: 1, startedMs: 0, lastActivityMs: 0, stateSource: titled ? "registry" : "store",
            title: titled ? title ?? id : nil)
    }

    private func rows(_ sessions: [MergedSession], home: String? = nil) -> [QuickPanelDataRow] {
        QuickPanelAgentSessionRows.rows(
            snapshot: AgentSessionsSnapshot(
                sessions: sessions, usage: [:], storeStatus: .available, kittyAvailable: true, takenMs: 0),
            kittyRows: [], home: home ?? self.home)
    }

    // MARK: Agent sessions

    func testClaudeAndCodexWorktreesFoldIntoTheirRepository() {
        let claude = QuickPanelAgentSessionRows.directory(
            for: "/Users/me/github/misc/daily-workspace/.claude/worktrees/mystifying-leavitt/Sources/", home: home)
        XCTAssertEqual(
            claude, .init(name: "daily-workspace", parent: "~/github/misc", worktree: "mystifying-leavitt"))
        let codex = QuickPanelAgentSessionRows.directory(
            for: "/Users/me/.codex/worktrees/4f2a/daily-workspace/Tests", home: home)
        XCTAssertEqual(codex, .init(name: "daily-workspace", worktree: "4f2a", codex: true))
        XCTAssertEqual(
            QuickPanelAgentSessionRows.directory(for: "/Users/me/github/misc/daily-workspace", home: home),
            .init(name: "daily-workspace", parent: "~/github/misc"))
        XCTAssertEqual(QuickPanelAgentSessionRows.directory(for: "/", home: home), .init(name: "/"))

        let listed = rows([
            session("plain", cwd: "/Users/me/github/misc/daily-workspace"),
            session("claude", cwd: "/Users/me/github/misc/daily-workspace/.claude/worktrees/mystifying-leavitt"),
            session("codex", agent: .codex, cwd: "/Users/me/.codex/worktrees/4f2a/daily-workspace"),
        ])
        XCTAssertEqual(Set(listed.map(\.section)), ["daily-workspace"])
        XCTAssertEqual(
            Set(listed.map(\.sectionDetail)), ["~/github/misc"],
            "the Codex worktree joins the one listed repository of its name")
        let detail = Dictionary(uniqueKeysWithValues: listed.map { ($0.title, $0.detail) })
        XCTAssertEqual(detail, ["plain": "terminal", "claude": "mystifying-leavitt", "codex": "4f2a"])
    }

    func testACodexWorktreeWhoseRepositoryNameIsAmbiguousKeepsItsOwnSubheading() {
        let listed = rows([
            session("a", cwd: "/Users/me/github/one/app"),
            session("b", cwd: "/Users/me/github/two/app"),
            session("c", agent: .codex, cwd: "/Users/me/.codex/worktrees/9z/app"),
        ])
        XCTAssertEqual(listed.map(\.sectionDetail), ["", "~/github/one", "~/github/two"])
        XCTAssertEqual(listed.first?.title, "c")
    }

    /// Store sessions never carry a title (`SessionMerger.fromStore`), and Claude's registry may not either.
    func testUntitledSessionsAreNamedByTheirAgentAndLookAlikesAddTheirShortID() {
        let repo = "/Users/me/github/misc/daily-workspace"
        let listed = rows([
            session("019a7f3e-aaaa", agent: .codex, cwd: repo, titled: false),
            session("019b8c4d-bbbb", agent: .codex, cwd: repo, titled: false),
            session("pi-1", agent: .pi, cwd: repo, titled: false, kitty: 12),
            session("oc-1", agent: .opencode, cwd: repo + "/Sources", titled: false),
            session("omp-1", agent: .omp, cwd: repo, titled: false, surface: .rex),
            session("cc-1", cwd: repo + "/.claude/worktrees/mystifying-leavitt", titled: false),
            session("cc-2", cwd: nil, titled: false),
            session("cc-3", cwd: nil, title: " ", surface: .claudeDesktop),
        ])
        for row in listed {
            XCTAssertNotEqual(row.title, row.section, row.id)
            XCTAssertNotEqual(row.title, row.detail, row.id)
            XCTAssertFalse(row.title.contains(" · "), row.id)
        }
        let byID = Dictionary(uniqueKeysWithValues: listed.map { ($0.id, $0) })
        XCTAssertEqual(byID["agent-session:codex:019a7f3e-aaaa"]?.title, "Codex")
        XCTAssertEqual(byID["agent-session:codex:019a7f3e-aaaa"]?.detail, "terminal · 019a7f3e")
        XCTAssertEqual(byID["agent-session:codex:019b8c4d-bbbb"]?.detail, "terminal · 019b8c4d")
        XCTAssertEqual(byID["agent-session:pi:pi-1"]?.title, "Pi")
        XCTAssertEqual(byID["agent-session:pi:pi-1"]?.detail, "Kitty 12", "unique already, so no id")
        XCTAssertEqual(byID["agent-session:opencode:oc-1"]?.title, "OpenCode")
        XCTAssertEqual(byID["agent-session:omp:omp-1"]?.title, "omp")
        let worktree = byID["agent-session:claude:cc-1"]
        XCTAssertEqual(worktree?.title, "Claude Code")
        XCTAssertEqual(worktree?.detail, "mystifying-leavitt")
        XCTAssertEqual(worktree?.section, "daily-workspace")
        XCTAssertEqual(byID["agent-session:claude:cc-2"]?.section, QuickPanelAgentSessionRows.noDirectory)
        XCTAssertEqual(byID["agent-session:claude:cc-3"]?.title, "Claude Code", "a blank title is no title")
    }

    func testDirectoriesSortByNameWithHomeAndMissingDirectoryLastAndWaitingSessionsFirst() {
        let listed = rows([
            session("z-idle", cwd: "/Users/me/github/Zeta"),
            session("none", cwd: nil),
            session("home", cwd: "/Users/me"),
            session("b-idle", cwd: "/Users/me/github/beta"),
            session("a-idle", cwd: "/Users/me/github/Alpha"),
            session("b-running", cwd: "/Users/me/github/beta", state: .running),
            session("b-attention", cwd: "/Users/me/github/beta", state: .attention),
            session("b-another", cwd: "/Users/me/github/beta"),
            session("empty", cwd: ""),
        ])
        XCTAssertEqual(
            listed.map(\.section),
            ["Alpha", "beta", "beta", "beta", "beta", "Zeta", "~", "No directory", "No directory"])
        XCTAssertEqual(
            listed.map(\.title),
            ["a-idle", "b-attention", "b-running", "b-another", "b-idle", "z-idle", "home", "empty", "none"])
    }

    func testRowsDropAgentPrefixesAndUsageButSearchStillFindsTheAgent() throws {
        let codex = session("c1", agent: .codex, cwd: "/Users/me/github/app", title: "fix lint")
        let usage = SessionUsage(
            tokens: TokenUsage(input: 2_000_000, output: 10), knownUSD: 3, hasEstimate: false, unpricedResponses: 0)
        let listed = QuickPanelAgentSessionRows.rows(
            snapshot: AgentSessionsSnapshot(
                sessions: [codex, session("c2", cwd: "/Users/me/github/app")], usage: [codex.id: usage],
                storeStatus: .available, kittyAvailable: true, takenMs: 0),
            kittyRows: [], home: home)
        let row = try XCTUnwrap(listed.first { $0.id == "agent-session:codex:c1" })
        XCTAssertEqual(row.title, "fix lint")
        XCTAssertEqual(row.detail, "terminal", "tokens and cost live on the session board")
        for word in ["Codex", "gpt-5.5-codex", "terminal", "~/github/app"] {
            XCTAssertTrue(row.keywords.contains(word), word)
        }
        XCTAssertFalse(listed.contains { $0.title.contains(" · ") })
    }

    func testAgentsListsSubheadingsAndHomeNestsThemUnderAgents() throws {
        let panel = QuickPanelController()
        let home = panel.dataProvider.home.path
        panel.agentSessions.replaceSnapshot(
            AgentSessionsSnapshot(
                sessions: [
                    session("a", cwd: home + "/github/misc/app", state: .running),
                    session("b", cwd: home + "/github/misc/app"),
                    session("w", cwd: home + "/github/web"),
                ],
                usage: [:], storeStatus: .available, kittyAvailable: true, takenMs: 0))
        let skin = QuickPanelPascalSkin(controller: panel)

        panel.navigate(to: .agents)
        let first = skin.sectionHeadings(in: panel.rows, at: 0)
        XCTAssertEqual(
            first,
            [.init(kind: .directory, title: "app", context: "~/github/misc", count: "2", spokenCount: "2 sessions")])
        XCTAssertEqual(skin.sectionHeadings(in: panel.rows, at: 1), [])
        XCTAssertEqual(
            skin.sectionHeadings(in: panel.rows, at: 2),
            [.init(kind: .directory, title: "web", context: "~/github", count: "1", spokenCount: "1 session")])

        panel.navigate(to: .home)
        XCTAssertEqual(
            skin.sectionHeadings(in: panel.rows, at: 0),
            [
                .init(kind: .source, title: "Agents", context: "3 sessions"),
                .init(
                    kind: .directory, title: "app", context: "~/github/misc", count: "2", spokenCount: "2 sessions"),
            ])

        // Search filters inside the groups and keeps the selection by identity across a refresh.
        panel.navigate(to: .agents)
        panel.query = "web"
        XCTAssertEqual(panel.rows.map(\.id), ["agent-session:claude:w"])
        XCTAssertEqual(skin.sectionHeadings(in: panel.rows, at: 0).map(\.title), ["web"])
        panel.query = ""
        panel.select(try XCTUnwrap(panel.rows.firstIndex { $0.id == "agent-session:claude:b" }))
        panel.updateRows()
        XCTAssertEqual(panel.rows[panel.selectedIndex].id, "agent-session:claude:b")
    }

    func testPagingStepsOverBothHeadingsOnHome() {
        let panel = QuickPanelController()
        func row(_ id: String, _ section: String) -> QuickPanelDataRow {
            var row = QuickPanelDataRow(id: "agent-session:\(id)", title: id, detail: "", group: "Agents")
            row.section = section
            return row
        }
        panel.rows = [row("a", "app"), row("b", "web"), QuickPanelDataRow(id: "s", title: "s", detail: "", group: "S")]
        XCTAssertEqual(panel.resultHeadings(in: panel.rows, at: 0).map(\.kind), [.source, .directory])
        XCTAssertEqual(panel.resultHeadings(in: panel.rows, at: 1).map(\.kind), [.directory])
        XCTAssertEqual(panel.resultHeadings(in: panel.rows, at: 2).map(\.kind), [.source])
        // Row a to b crosses one subheading (36 + 30 + 6 = 72); b to s one heading (72 more).
        panel.resultViewportHeight = 143
        XCTAssertEqual(panel.pageStep(1), 1)
        panel.resultViewportHeight = 144
        XCTAssertEqual(panel.pageStep(1), 2)
        XCTAssertEqual(QuickPanelListSections.height(of: 2), 66)
    }

    // MARK: Files and projects

    private func provider() -> QuickPanelDataProvider {
        QuickPanelDataProvider(
            home: URL(fileURLWithPath: home), dotfiles: URL(fileURLWithPath: "/nonexistent/dotfiles"),
            bundledShortcuts: URL(fileURLWithPath: "/nonexistent/shortcuts"), desktopDiscovery: { [] },
            rexExecutable: nil, run: { _, _, _ in throw QuickPanelCommandError.ioFailed })
    }

    func testProjectsGroupByParentFolderWithoutPathsOrLaunchKeys() throws {
        var snapshot = QuickPanelDataSnapshot()
        let targets = """
            /Users/me/github/misc/daily-workspace\tdaily-workspace
            /Users/me/github/luuna/luuna\tluuna
            ssh:box\tbox
            /Users/me/github/misc/other\tother
            """
        provider().parseTargets(Data(targets.utf8), into: &snapshot)
        XCTAssertEqual(snapshot.projects.map(\.title), ["daily-workspace", "other", "luuna"])
        XCTAssertEqual(snapshot.projects.map(\.section), ["~/github/misc", "~/github/misc", "~/github/luuna"])
        XCTAssertTrue(snapshot.projects.allSatisfy { $0.detail.isEmpty && $0.keys.isEmpty })
        XCTAssertFalse(snapshot.projects.contains { $0.keys.contains("launch") })

        let panel = QuickPanelController()
        panel.dataProvider.replaceSnapshot(snapshot)
        panel.navigate(to: .projects)
        let skin = QuickPanelPascalSkin(controller: panel)
        XCTAssertEqual(
            skin.sectionHeadings(in: panel.rows, at: 0),
            [.init(kind: .directory, title: "~/github/misc", count: "2", spokenCount: "2 projects")])
        XCTAssertEqual(skin.sectionHeadings(in: panel.rows, at: 1), [])
        // Return runs `row.action` (open the folder); ⌘↵ (`panel.actions`) runs `row.alternate` (launch tools).
        XCTAssertEqual(
            skin.actionHints(for: panel.rows[0]), [.init(keys: "↵", label: "open"), .init(keys: "⌘↵", label: "launch")])
        panel.query = "misc"
        XCTAssertEqual(panel.rows.map(\.title), ["daily-workspace", "other"], "the folder path stays searchable")
    }

    func testFilesGroupByFolderAndKeepTheOpenBadge() {
        var snapshot = QuickPanelDataSnapshot()
        let kitty = """
            {"kitty":true,"agents":[],"sessions":[],"files":[
              {"name":"home","path":"/Users/me/.config/kitty/sessions/home.kitty-session","open":true},
              {"name":".zshrc","path":"/Users/me/.zshrc"},
              {"name":"work","path":"/Users/me/.config/kitty/sessions/work.kitty-session"}]}
            """
        provider().parseKitty(Data(kitty.utf8), into: &snapshot)
        XCTAssertEqual(snapshot.files.map(\.title), ["home", "work", ".zshrc"])
        XCTAssertEqual(snapshot.files.map(\.section), ["~/.config/kitty/sessions", "~/.config/kitty/sessions", "~"])
        XCTAssertEqual(snapshot.files.map(\.badge), ["open", "", ""])
        XCTAssertTrue(snapshot.files.allSatisfy(\.detail.isEmpty))
    }
}
