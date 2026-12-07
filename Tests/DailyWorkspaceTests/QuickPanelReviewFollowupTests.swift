import AppKit
import XCTest

@testable import AgentSessionsCore
@testable import DailyWorkspace

private actor DeferredPanelRunner {
    private var pending: [CheckedContinuation<QuickPanelCommandOutput, Never>] = []
    var count: Int { pending.count }

    func run() async -> QuickPanelCommandOutput {
        await withCheckedContinuation { pending.append($0) }
    }

    func finish() {
        for continuation in pending {
            continuation.resume(returning: .init(stdout: Data(), exitStatus: 0))
        }
        pending = []
    }
}

@MainActor
final class QuickPanelReviewFollowupTests: XCTestCase {
    func testSingularAndPluralTabBadgesAreParsedExactly() {
        let provider = fixtureProvider()
        var snapshot = QuickPanelDataSnapshot()
        provider.parseKitty(
            Data(
                #"{"kitty":true,"agents":[],"files":[],"sessions":[{"name":"one","tabs":1},{"name":"current","tabs":1,"current":true},{"name":"many","tabs":2}]}"#
                    .utf8), into: &snapshot)
        XCTAssertEqual(snapshot.sessions.map(\.badge), ["1 tab", "1 tab · current", "2 tabs"])
    }

    func testReplacementCancelsRefreshAndRejectsItsLateCompletion() async {
        let runner = DeferredPanelRunner()
        let root = URL(fileURLWithPath: "/nonexistent/quick-panel-fixture")
        let provider = QuickPanelDataProvider(
            home: root, dotfiles: root, bundledShortcuts: root, desktopDiscovery: { [] }, rexExecutable: nil,
            run: { _, _, _ in await runner.run() })
        let refresh = Task { await provider.refresh() }
        while await runner.count < 3 { await Task.yield() }
        var fixture = QuickPanelDataSnapshot()
        fixture.notices = ["fixture"]
        provider.replaceSnapshot(fixture)
        XCTAssertEqual(provider.refreshState, .ready)
        await runner.finish()
        await refresh.value
        XCTAssertEqual(provider.snapshot.notices, ["fixture"])
        XCTAssertEqual(provider.refreshState, .ready)
    }

    func testEveryRowActionHintHasAFooterAction() {
        let controller = QuickPanelController()
        let snapshot = QuickPanelSnapshotFixtures.rows(home: "/fixture")
        for route in QuickPanelRoute.visibleRoutes {
            controller.currentRoute = route
            let skin = QuickPanelPascalSkin(controller: controller)
            for row in snapshot.searchRows(for: route) {
                for hint in skin.actionHints(for: row) {
                    XCTAssertNotNil(skin.footerAction(for: hint.keys), "\(route): \(row.id): \(hint.keys)")
                }
            }
        }
        controller.currentRoute = .shortcuts
        controller.shortcutTool = "kitty"
        let skin = QuickPanelPascalSkin(controller: controller)
        let row = QuickPanelDataRow(id: "shortcut", title: "Preview", detail: "", group: "Shortcuts", keys: "⌘P")
        XCTAssertEqual(skin.actionHints(for: row).map(\.label), ["preview"])
        XCTAssertNotNil(skin.footerAction(for: "↵"))
    }

    func testMusicFooterReturnOnlyFocusesTracksFromPlaylists() async throws {
        let music = QuickPanelMusic(
            transport: QuickPanelAccessoryMusicTransport(), observesSleep: false, automaticPolling: false)
        try await music.load()
        let controller = QuickPanelController(music: music)
        controller.currentRoute = .music
        controller.updateRows()
        controller.focusedPane = "playlists"
        var actions: [QuickPanelMusicAction] = []
        controller.onMusicAction = { actions.append($0) }
        let skin = QuickPanelPascalSkin(controller: controller)
        XCTAssertEqual(skin.actionHints(for: try XCTUnwrap(controller.rows.first)).first?.label, "tracks")
        try XCTUnwrap(skin.footerAction(for: "↵"))()
        XCTAssertEqual(controller.focusedPane, "document")
        XCTAssertTrue(actions.isEmpty)
        controller.focusedPane = "playlists"
        XCTAssertTrue(controller.handleKey(keyCode: 36))
        XCTAssertEqual(controller.focusedPane, "document")
        XCTAssertTrue(actions.isEmpty)
    }

    func testShortcutPreviewIsInformationalAndDismissible() {
        let controller = QuickPanelController()
        controller.currentRoute = .shortcuts
        controller.shortcutTool = "fixture"
        controller.rows = [.init(id: "preview", title: "Preview", detail: "", group: "Shortcuts", keys: "⌘P")]
        controller.activateSelected()
        let skin = QuickPanelPascalSkin(controller: controller)
        XCTAssertEqual(skin.activeToast?.informational, true)
        XCTAssertEqual(skin.activeToast?.isError, false)
        controller.dismissToast()
        XCTAssertNil(skin.activeToast)
        controller.showToast("Copied")
        XCTAssertEqual(skin.activeToast?.informational, false)
        controller.reportError("Failed")
        XCTAssertEqual(skin.activeToast?.isError, true)
        controller.reportError(nil)
        controller.dismissToast()
        XCTAssertNil(skin.activeToast)
    }

    func testStorageCaptionDoesNotPromisePersistenceAfterFailure() {
        XCTAssertEqual(QuickPanelChatStorage.caption(saving: true, error: nil), "Chats are saved on this Mac")
        XCTAssertEqual(QuickPanelChatStorage.caption(saving: false, error: nil), "Chats stay until the app quits")
        XCTAssertEqual(
            QuickPanelChatStorage.caption(saving: true, error: "Disk full"), "Chat storage unavailable: Disk full")
    }

    func testAttentionFixtureInstallsWithoutReadingOrOpeningPanel() {
        let attention = QuickPanelSessionAttention(
            load: { _, _ in
                XCTFail("Fixture must not read live state")
                return []
            },
            frontmost: {
                XCTFail("Fixture must not inspect frontmost app")
                return nil
            })
        attention.onNewAttention = { _ in XCTFail("Fixture must not open panel") }
        attention.onChange = { XCTFail("Fixture installation must not run callbacks") }
        let sessions = QuickPanelSnapshotFixtures.agentSessions(home: "/fixture").sessions
        attention.replaceSnapshot(sessions)
        XCTAssertEqual(attention.sessions, sessions.filter { $0.state == .attention })
    }

    private func fixtureProvider() -> QuickPanelDataProvider {
        let root = URL(fileURLWithPath: "/nonexistent/quick-panel-fixture")
        return QuickPanelDataProvider(
            home: root, dotfiles: root, bundledShortcuts: root, desktopDiscovery: { [] }, rexExecutable: nil)
    }
}
