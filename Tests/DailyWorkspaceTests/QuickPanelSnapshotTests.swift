import AgentSessionsCore
import AppKit
import SwiftUI
import XCTest

@testable import DailyWorkspace

/// One Quick Panel screen in one state. `name` is lowerCamelCase, so a file name splits cleanly on hyphens.
private struct PanelScene {
    let name: String
    var options = SnapshotOptions()
    /// Puts a fresh panel (fixture rows installed, on Home) into this state before it is drawn.
    var prepare: @MainActor (PanelStage) throws -> Void = { _ in }
}

/// Opt-in Quick Panel snapshots for design review, gated like `ScreenSnapshotTests`: skipped unless
/// `DW_SNAPSHOT_DIR` is set, so plain `swift test` stays hermetic and writes nothing:
///
///     DW_SNAPSHOT_DIR=/tmp/qp swift test --filter QuickPanelSnapshotTests
///
/// Writes `quickPanel-<scene>-<default|large>.png`: the panel at Interface Size Default and Large over a dark desktop
/// gradient (the live behind-window blur can't draw offscreen). Rows are fixtures and the AppModel is
/// `SnapshotWorkspace`'s fakes: no `lu`, agentctl store, Kitty or dotfiles helper, Music, network or real vault.
/// `DW_SNAPSHOT_FILTER=agents` renders only scenes whose name contains the text; `DW_SNAPSHOT_SCALE=2` draws at
/// Retina density. Usage and session-board statistics are fixtures; their rows use the production renderers.
@MainActor
final class QuickPanelSnapshotTests: XCTestCase {
    private static let scenes: [PanelScene] = [
        PanelScene(name: "home"),
        PanelScene(name: "attentionAccessory") { stage in
            stage.controller.sessionAttention.replaceSnapshot(
                stage.controller.agentSessions.snapshot?.sessions ?? [])
            stage.controller.updateRows()
        },
        PanelScene(name: "nowPlayingAccessory") { stage in
            Task { try await stage.controller.music.load() }
            RunLoopSpin.spin(until: { stage.controller.music.status != nil }, timeout: 2)
            stage.controller.currentRoute = .music
            stage.controller.updateRows()
        },
        PanelScene(name: "agents") { $0.go(.agents) },
        PanelScene(name: "sessionBoard") { $0.showSessionBoard() },
        // Claude Code waiting on a permission prompt; the OpenCode tab can't report, so it is listed as not reporting.
        PanelScene(name: "attention") { $0.showAttention(sketchyBar: false) },
        // An OpenCode agent SketchyBar lists as waiting, selected, with its terminal preview open.
        PanelScene(name: "attentionPreview") { $0.showAttention(sketchyBar: true) },
        PanelScene(name: "shortcuts") { $0.go(.shortcuts) },
        PanelScene(name: "shortcutTool") { stage in
            stage.go(.shortcuts)
            stage.controller.shortcutTool = "kitty"
            stage.controller.updateRows()
        },
        PanelScene(name: "files") { $0.go(.files) },
        PanelScene(name: "filesMarkdown") { try QuickPanelSnapshotFixtures.markdownFile($0.controller, $0.test) },
        PanelScene(name: "projects") { $0.go(.projects) },
        PanelScene(name: "sessions") { $0.go(.sessions) },
        PanelScene(name: "workspaces") { $0.go(.workspaces) },
        PanelScene(name: "ssh") { $0.go(.ssh) },
        PanelScene(name: "tmux") { $0.go(.tmux) },
        PanelScene(name: "usage") { stage in
            // Set the route without navigate's real-store refresh; these are the same rendered usage rows.
            stage.controller.currentRoute = .usage
            let record = UsageRecord(
                agent: .claude, responseKey: "fixture", sessionID: "fixture", model: "claude-opus-5-5",
                timestampMs: 1_800_000_000_000, usage: TokenUsage(input: 18_000, cacheRead: 42_000, output: 3200))
            let summary = UsageSummary.build([record], fromMs: 0, toMs: 1_800_000_000_001)
            stage.controller.rows = QuickPanelAgentSessionRows.usageRows(
                .success(
                    QuickPanelUsageSnapshot(today: summary, week: summary, month: summary, rateLimits: [], takenMs: 0)))
        },
        PanelScene(name: "daily") { $0.go(.daily) },
        PanelScene(name: "board") { stage in
            stage.workspace.selectLuunaProject("daily-workspace", tab: .board)
            stage.go(.board)
        },
        PanelScene(name: "boardConfirm") { stage in
            stage.workspace.model.luunaWork.ticketWriter = FakeLuunaTicketWriter()
            stage.workspace.selectLuunaProject("daily-workspace", tab: .board)
            stage.go(.board)
            stage.controller.askBoardChange(.close)
            XCTAssertNotNil(stage.controller.board.confirmation)
        },
        PanelScene(name: "monitor") { $0.showMonitor() },
        PanelScene(name: "calendar") { $0.go(.calendar) },
        PanelScene(name: "system") { $0.go(.system) },
        PanelScene(name: "palette") { $0.controller.toggleCommandPalette() },
        // Filtered to the Appearance group, with the Interface Size checkmark.
        PanelScene(name: "paletteSize") { stage in
            stage.controller.toggleCommandPalette()
            stage.controller.palette.query = "size"
        },
        PanelScene(name: "menu") { $0.controller.openMenuPopup("Context") },
        PanelScene(name: "search") { stage in
            stage.controller.focusedPane = "command"
            stage.controller.query = "daily"
        },
        // A conversation on the AI page, with the chat before it listed under CHATS.
        PanelScene(name: "ai", options: connected) { stage in
            stage.workspace.ask(SnapshotConversation.questions[0])
            stage.controller.toggleAIPopup()
            stage.workspace.ask(SnapshotConversation.questions[1])
        },
        PanelScene(name: "aiNew", options: connected) { stage in
            for question in SnapshotConversation.questions { stage.workspace.ask(question) }
            stage.controller.toggleAIPopup()
        },
        PanelScene(name: "aiActions", options: connected) { stage in
            stage.controller.toggleAIPopup()
            stage.controller.aiPopup.show(.actions)
        },
        PanelScene(name: "aiOff") { $0.controller.toggleAIPopup() },
        PanelScene(name: "aiCommands", options: connected) { stage in
            stage.controller.toggleAIPopup()
            stage.workspace.model.navigation.assistantDraft = "/"
        },
        // The Assistant on with no key saved: the Models list stops at its no-key status. With a key it would ask
        // the provider's API for models, which a test never does.
        PanelScene(name: "aiModels") { stage in
            stage.workspace.model.preferences.assistantEnabled = true
            stage.controller.toggleAIPopup()
            stage.controller.showModelPicker()
        },
        PanelScene(name: "workspace") { try $0.openWorkspace(tab: .overview) },
        PanelScene(name: "workspaceGit") { try $0.openWorkspace(tab: .git) },
        PanelScene(name: "workspaceHarness") { try $0.openWorkspace(tab: .harness) },
        PanelScene(name: "toast") { stage in
            stage.go(.files)
            stage.controller.reportError("Kitty is not running, so the tab could not open.")
        },
        // Set directly: `showToast` hides it after 2 s, before the Large drawing.
        PanelScene(name: "toastNotice") { stage in
            stage.go(.files)
            stage.controller.toastMessage = "Copied path"
        },
        // Every source failed: Kitty's helper is unavailable and the agentctl store was never set up.
        PanelScene(name: "unavailable") { $0.showUnavailable() },
        // A finished refresh that found no files: "Nothing here yet".
        PanelScene(name: "empty") { stage in
            var snapshot = stage.controller.dataProvider.snapshot
            snapshot.files = []
            stage.controller.dataProvider.replaceSnapshot(snapshot)
            stage.go(.files)
        },
        // No rows and no finished refresh yet: "Loading source results…".
        PanelScene(name: "loading") { stage in
            stage.controller.dataProvider.snapshot.files = []
            stage.controller.dataProvider.cancelRefresh()
            stage.go(.files)
        },
        PanelScene(name: "noMatches") { stage in
            stage.controller.focusedPane = "command"
            stage.controller.query = "zzz no such row"
        },
    ]

    private static var connected: SnapshotOptions { SnapshotOptions(assistantConnected: true) }

    func testRenderEveryQuickPanelScreen() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let path = environment["DW_SNAPSHOT_DIR"], !path.isEmpty else {
            throw XCTSkip("Set DW_SNAPSHOT_DIR to render Quick Panel snapshots.")
        }
        let directory = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        _ = NSApplication.shared
        SnapshotFonts.registerRepositoryFonts()
        let filter = environment["DW_SNAPSHOT_FILTER"].flatMap { $0.isEmpty ? nil : $0 }
        let scale = environment["DW_SNAPSHOT_SCALE"].flatMap(Double.init).map { CGFloat($0) }
        let renderer = PanelRenderer(directory: directory, scale: scale)

        let selected = Self.scenes.filter { scene in filter.map { scene.name.contains($0) } ?? true }
        XCTAssertFalse(selected.isEmpty, "No scene matches DW_SNAPSHOT_FILTER")
        var written: [String] = []
        for scene in selected {
            let workspace = try SnapshotWorkspace(options: scene.options, testCase: self)
            let stage = PanelStage(workspace: workspace, test: self)
            try scene.prepare(stage)
            RunLoopSpin.spin(for: 0.3)
            for size in [QuickPanelInterfaceSize.standard, .large] {
                stage.controller.setInterfaceSize(size)
                let name = "quickPanel-\(scene.name)-\(size.title.lowercased())"
                try renderer.render(stage.controller, name: name)
                written.append(name)
            }
        }
        print("Wrote \(written.count) Quick Panel snapshots to \(directory.path)")
    }
}

/// A panel with fixture rows over `SnapshotWorkspace`'s model, and the steps that put it into a state.
@MainActor
private final class PanelStage {
    let workspace: SnapshotWorkspace
    let controller = QuickPanelController(
        music: QuickPanelMusic(
            transport: QuickPanelAccessoryMusicTransport(), observesSleep: false, automaticPolling: false))
    let test: XCTestCase
    var home: String { controller.dataProvider.home.path }

    init(workspace: SnapshotWorkspace, test: XCTestCase) {
        self.workspace = workspace
        self.test = test
        // `configure(model:)` is skipped on purpose: it starts watchers over the real agentctl store and attention file.
        controller.model = workspace.model
        // Installed as a finished refresh; nothing runs.
        controller.dataProvider.replaceSnapshot(QuickPanelSnapshotFixtures.rows(home: home))
        controller.agentSessions.replaceSnapshot(QuickPanelSnapshotFixtures.agentSessions(home: home))
        controller.updateRows()
    }

    func go(_ route: QuickPanelRoute) { controller.navigate(to: route) }

    /// The controller's attention sources read only real state (SketchyBar's file, the agentctl store), so the rows
    /// are built with its own row functions and set directly.
    func showAttention(sketchyBar: Bool) {
        go(.attention)
        let live = controller.agentSessions.snapshot
        let waiting = live?.sessions.filter { $0.state == .attention } ?? []
        let sessions = QuickPanelAgentSessionRows.attentionRows(
            waiting, live: live, excludingKittyWindows: [], home: home)
        guard sketchyBar else {
            controller.rows =
                sessions
                + QuickPanelAgentSessionRows.attentionCoverage(
                    snapshot: live, kittyRows: controller.dataProvider.snapshot.agents)
            return
        }
        let opencode = QuickPanelDataRow(
            id: "attention:31:4:6:ses_8c:permission", title: "refactor tokenizer", detail: "\(home)/github/atlas-index",
            group: "Attention · OpenCode", badge: "permission", status: "attention")
        controller.rows = [opencode] + sessions
        controller.attentionPreview = QuickPanelSnapshotFixtures.terminalPreview
    }

    /// The session board without `openBoard` (which reads the real agentctl store): the fixture session replaces its
    /// namesake in the list, and its statistics are installed directly.
    func showSessionBoard() {
        let board = QuickPanelSnapshotFixtures.sessionBoard(home: home)
        if var live = controller.agentSessions.snapshot {
            live.sessions = [board.session] + live.sessions.filter { $0.title != board.session.title }
            controller.agentSessions.replaceSnapshot(live)
        }
        go(.agents)
        controller.sessionPage = board.session.id
        controller.agentSessions.replaceBoard(.success(board), sessionID: board.session.id)
        controller.updateRows()
    }

    /// Real readings of this Mac (the panel only reads them); the process list is a fixture.
    func showMonitor() {
        go(.monitor)
        for _ in 0..<24 {
            controller.monitor.takeSample()
            RunLoopSpin.spin(for: 0.04)
        }
        controller.monitor.apply(processes: QuickPanelSnapshotFixtures.processes)
        controller.updateRows()
    }

    func showUnavailable() {
        var snapshot = QuickPanelDataSnapshot()
        snapshot.agents = [.unavailable("Agents", "Kitty helper unavailable")]
        snapshot.sessions = [.unavailable("Sessions", "Kitty helper unavailable")]
        snapshot.files = [.unavailable("Files", "Kitty helper unavailable")]
        snapshot.notices = ["Kitty sessions unavailable"]
        controller.dataProvider.replaceSnapshot(snapshot)
        controller.agentSessions.replaceSnapshot(
            AgentSessionsSnapshot(
                sessions: [], usage: [:], storeStatus: .uninitialized, kittyAvailable: false, takenMs: 0))
        controller.updateRows()
    }

    /// The workspace page over a throwaway Git repository, read with the panel's own read-only `git` calls. Launch rows
    /// (from a dotfiles helper in the app) are fixtures.
    func openWorkspace(tab: QuickPanelWorkspaceTab) throws {
        let parent = try makeTemporaryVault(test)
        let path = try QuickPanelSnapshotRepository.make(in: parent).path
        controller.harness.home = try QuickPanelSnapshotRepository.makeHome(in: parent)
        controller.workspacePath = path
        let short = controller.shortPath(path)
        let launches = [("claude", "Claude Code"), ("codex", "Codex"), ("opencode", "OpenCode")].map { tool, title in
            QuickPanelDataRow(
                id: "launch:\(path):\(tool)", title: "Start \(title)", detail: "New agent session in \(short)",
                group: "Agents", action: .launch(path: path, tool: tool))
        }
        let kitty = QuickPanelDataRow(
            id: "detail:kitty:\(path)", title: "New Kitty session here", detail: short, group: "Open",
            action: .openTarget(path))
        controller.workspaceRows = [kitty] + controller.workspaceLocalRows(path) + launches
        controller.updateRows()
        RunLoopSpin.spin(until: { self.controller.insights.report != nil }, timeout: 5)
        guard tab != .overview else { return }
        controller.selectWorkspaceTab(tab)
        RunLoopSpin.spin(
            until: { tab == .git ? !self.controller.gitHub.files.isEmpty : !self.controller.harness.files.isEmpty },
            timeout: 5)
    }
}
