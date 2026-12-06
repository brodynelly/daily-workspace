import AppKit
import DailyCore
import SwiftUI
import XCTest

@testable import DailyWorkspace

/// One screen in one state. `screen` and `state` are lowerCamelCase, so a file name splits cleanly on hyphens.
struct SnapshotScene {
    let screen: String
    let state: String
    var options = SnapshotOptions()
    /// Window sizes for this scene; nil draws `SnapshotRenderer.sizes` (1440 and 860 wide).
    var sizes: [CGSize]?
    /// Draws first-launch setup open at this page over the main window (`SnapshotWorkspace.onboardingWindow`).
    var onboarding: OnboardingFlow.Step?
    var surface = SnapshotSurface.main
    /// Puts the workspace into this state before each window is drawn (navigation, selection, conversation).
    var prepare: @MainActor (SnapshotWorkspace) -> Void = { _ in }

    var name: String { "\(screen)-\(state)" }
}

/// Opt-in screen snapshots for design review. Skipped unless `DW_SNAPSHOT_DIR` is set, so plain `swift test`
/// stays hermetic and writes nothing:
///
///     DW_SNAPSHOT_DIR=/tmp/snapshots swift test --filter ScreenSnapshotTests
///
/// Writes `<screen>-<state>-<light|dark>-<width>.png` for every scene below at 1440×900 and 860×620 (or the
/// scene's own `sizes`, such as the 760×620 minimum window).
/// `DW_SNAPSHOT_FILTER=notes` renders only scenes whose name contains the text; `DW_SNAPSHOT_SCALE=2` draws
/// at Retina density. `DW_SNAPSHOT_DISPLAY_SIZE=1` renders at the current Mac display size.
/// To add a state, append a `SnapshotScene` to `scenes`.
@MainActor
final class ScreenSnapshotTests: XCTestCase {
    static let scenes: [SnapshotScene] = [
        SnapshotScene(screen: "today", state: "populated"),
        SnapshotScene(screen: "today", state: "noVault", options: SnapshotOptions(vault: false, tasks: false)),
        SnapshotScene(screen: "today", state: "inspector", options: connected) { workspace in
            workspace.ask(SnapshotConversation.questions[0])
            workspace.model.navigation.showingAssistantPanel = true
        },
        SnapshotScene(screen: "projects", state: "browsing") { $0.go(.projects) },
        SnapshotScene(screen: "projects", state: "board") {
            $0.selectLuunaProject("daily-workspace", tab: .board)
        },
        SnapshotScene(screen: "projects", state: "boardTicket") { workspace in
            workspace.selectLuunaProject("daily-workspace", tab: .board)
            let work = workspace.model.luunaWork
            work.selectTicket("tkt_7f3a91c2e4b5")
            Task { await work.refreshSelectedTicket() }
            RunLoopSpin.spin(for: 0.4)
        },
        SnapshotScene(screen: "projects", state: "expertise") {
            $0.selectLuunaProject("daily-workspace", tab: .expertise)
        },
        SnapshotScene(screen: "projects", state: "prompts") {
            $0.selectLuunaProject("daily-workspace", tab: .prompts)
        },
        SnapshotScene(screen: "projects", state: "roots") {
            $0.selectLuunaProject("daily-workspace", tab: .roots)
        },
        SnapshotScene(screen: "projects", state: "context") { workspace in
            workspace.selectLuunaProject(
                "daily-workspace", tab: .board, linkHub: SnapshotVault.hubPath)
            workspace.model.navigation.screenInspector = .projectContext
        },
        SnapshotScene(screen: "projects", state: "notConnected", options: SnapshotOptions(luunaConnected: false)) {
            $0.go(.projects)
        },
        SnapshotScene(screen: "projects", state: "selected") { workspace in
            workspace.go(.projects)
            workspace.selectProject("daily-workspace", bindLuuna: true)
        },
        SnapshotScene(screen: "openLoops", state: "populated", options: mail(SnapshotMail.couple)) {
            $0.go(.openLoops)
        },
        SnapshotScene(screen: "openLoops", state: "mailHeavy", options: mail(SnapshotMail.heavy, incomplete: true)) {
            $0.go(.openLoops)
        },
        // Open Loops lists local tasks only; the inspector shows what shares the selected task's words.
        SnapshotScene(screen: "openLoops", state: "related") { workspace in
            workspace.selectLuunaProject("daily-workspace", tab: .board, linkHub: SnapshotVault.hubPath)
            workspace.go(.openLoops)
            _ = workspace.model.tasks.add(title: "Finish the snapshot harness for the native toolbar", due: nil)
            RunLoopSpin.spin(for: 0.2)
            workspace.model.navigation.relatedLoop =
                workspace.model.openLoops.loops.first { $0.title.hasPrefix("Finish the snapshot") }?.id
            workspace.model.navigation.screenInspector = .loopContext
            RunLoopSpin.spin(for: 0.6)
        },
        SnapshotScene(screen: "mail", state: "populated", options: mail(SnapshotMail.couple)) { $0.go(.mail) },
        SnapshotScene(screen: "mail", state: "capped", options: mail(SnapshotMail.heavy, incomplete: true)) {
            $0.go(.mail)
        },
        SnapshotScene(screen: "mail", state: "off") { $0.go(.mail) },
        SnapshotScene(
            screen: "reminders", state: "allowed",
            options: SnapshotOptions(remindersAuthorized: true, reminderEntries: SnapshotReminders.some)
        ) { $0.go(.reminders) },
        SnapshotScene(screen: "reminders", state: "notAllowed") { $0.go(.reminders) },
        SnapshotScene(screen: "feed", state: "populated") { $0.go(.feed) },
        SnapshotScene(screen: "feed", state: "sourceFailure") { workspace in
            workspace.go(.feed)
            RunLoopSpin.wait { await workspace.model.feed.refresh() }
        },
        SnapshotScene(screen: "feed", state: "loading", options: SnapshotOptions(feedLoading: true)) { $0.go(.feed) },
        SnapshotScene(
            screen: "debugLog", state: "populated",
            sizes: [CGSize(width: 960, height: 520), CGSize(width: 640, height: 320)], surface: .debugLog),
        SnapshotScene(screen: "calendar", state: "eventEditor", surface: .eventEditor) { $0.go(.calendar) },
        SnapshotScene(screen: "calendar", state: "newEvent", surface: .newEvent) { $0.go(.calendar) },
        SnapshotScene(screen: "calendar", state: "noWritableCalendar", surface: .newEvent) {
            $0.go(.calendar)
            $0.calendarStore.calendars = []
        },
        SnapshotScene(
            screen: "calendar", state: "monthPicker", sizes: [CGSize(width: 280, height: 500)], surface: .monthPicker
        ) { $0.model.calendar.reload() },
        SnapshotScene(screen: "assistant", state: "review", options: connected, surface: .review) { workspace in
            workspace.go(.assistant)
            _ = try? workspace.model.vaultChanges.propose(
                .edit(path: SnapshotVault.longNotePath, old: "# Toolbar design", new: "## Toolbar design"),
                summary: "Review a heading change", run: AgentRunContext(origin: "chat", conversationID: nil))
        },
        SnapshotScene(screen: "notes", state: "editor") { $0.openNote(SnapshotVault.longNotePath) },
        SnapshotScene(screen: "notes", state: "backlinks") { workspace in
            workspace.openNote(SnapshotVault.longNotePath)
            workspace.model.navigation.screenInspector = .backlinks
        },
        // The narrowest window with the sidebar shown: Go to… is an icon, the screen's actions fold into More,
        // Ask AI and Capture stay.
        SnapshotScene(screen: "notes", state: "minimumWidth", sizes: [SnapshotRenderer.minimumSize]) {
            $0.openNote(SnapshotVault.longNotePath)
        },
        SnapshotScene(screen: "notes", state: "search") { workspace in
            workspace.go(.notes)
            workspace.model.navigation.notesMode = .search
        },
        SnapshotScene(screen: "calendar", state: "notAuthorized", options: SnapshotOptions(calendarAuthorized: false)) {
            $0.go(.calendar)
        },
        SnapshotScene(screen: "calendar", state: "week") { $0.go(.calendar) },
        SnapshotScene(screen: "assistant", state: "conversation", options: connected) { workspace in
            workspace.go(.assistant)
            for question in SnapshotConversation.questions { workspace.ask(question) }
        },
        SnapshotScene(screen: "assistant", state: "details", options: connected) { workspace in
            workspace.go(.assistant)
            for question in SnapshotConversation.questions { workspace.ask(question) }
            workspace.model.navigation.screenInspector = .conversationDetails
        },
        SnapshotScene(screen: "assistant", state: "notConnected") { $0.go(.assistant) },
        SnapshotScene(screen: "settings", state: "vault") { $0.model.navigation.showSettings(tab: .vault) },
        SnapshotScene(screen: "settings", state: "ai", options: connected) {
            $0.model.navigation.showSettings(tab: .ai)
        },
        SnapshotScene(screen: "settings", state: "permissions") {
            $0.model.navigation.showSettings(tab: .permissions)
        },
        SnapshotScene(screen: "capture", state: "sheet") { $0.model.navigation.showQuickCapture = true },
        SnapshotScene(screen: "palette", state: "open") { $0.model.navigation.showCommandPalette = true },
        SnapshotScene(screen: "settings", state: "editor") { $0.model.navigation.showSettings(tab: .editor) },
        SnapshotScene(screen: "settings", state: "keyboard") { $0.model.navigation.showSettings(tab: .keyboard) },
        SnapshotScene(screen: "settings", state: "luuna") { $0.model.navigation.showSettings(tab: .luuna) },
        SnapshotScene(screen: "settings", state: "minimumWidth", sizes: [SnapshotRenderer.minimumSize]) {
            $0.model.navigation.showSettings(tab: .ai)
        },
        SnapshotScene(screen: "capture", state: "minimumWidth", sizes: [SnapshotRenderer.minimumSize]) {
            $0.model.navigation.showQuickCapture = true
        },
        SnapshotScene(screen: "settings", state: "noVault", options: SnapshotOptions(vault: false, tasks: false)) {
            $0.model.navigation.showSettings(tab: .vault)
        },
        // Calendar not connected on Today: the agenda's permission state and the "—" events count.
        SnapshotScene(screen: "today", state: "calendarOff", options: SnapshotOptions(calendarAuthorized: false)),
        // The narrowest window: the week's actions fold into More and the month opens from the title.
        SnapshotScene(screen: "calendar", state: "minimumWidth", sizes: [SnapshotRenderer.minimumSize]) {
            $0.go(.calendar)
        },
        // The narrowest window: the project list folds away behind the toolbar's Project list toggle (in More).
        SnapshotScene(screen: "projects", state: "minimumWidth", sizes: [SnapshotRenderer.minimumSize]) { workspace in
            workspace.go(.projects)
            workspace.selectProject("daily-workspace", bindLuuna: true)
        },
        // A tall window that shows the whole project detail: repositories, where you left off, Luuna board and
        // tickets.
        SnapshotScene(screen: "projects", state: "wholeDetail", sizes: [CGSize(width: 1440, height: 1800)]) {
            $0.go(.projects)
            $0.selectProject("daily-workspace", bindLuuna: true)
        },
        SnapshotScene(screen: "notes", state: "narrowPreview", sizes: [SnapshotRenderer.minimumSize]) {
            $0.openNote(SnapshotVault.longNotePath)
            $0.model.preferences.showNotePreview = true
        },
        SnapshotScene(screen: "notes", state: "preview") { workspace in
            workspace.openNote(SnapshotVault.longNotePath)
            workspace.model.preferences.showNotePreview = true
        },
        SnapshotScene(screen: "notes", state: "conflict") { workspace in
            workspace.openNote(SnapshotVault.longNotePath)
            let document = workspace.model.document
            document.userEdited(document.text + "\nAn edit made in the app.\n")
            if let url = document.url { try? write("# Toolbar design\n\nEdited in Obsidian.\n", to: url) }
            document.checkExternalChange()
        },
        SnapshotScene(screen: "notes", state: "noNote") { workspace in
            // Detaching and reattaching the vault closes the open note without touching any file.
            let document = workspace.model.document
            document.attach(nil)
            document.attach(workspace.model.vaultSession.vault)
            workspace.go(.notes)
        },
        // The Assistant before the first question: the empty state where the turns would start, the composer
        // pinned at the bottom.
        SnapshotScene(screen: "assistant", state: "empty", options: connected) { $0.go(.assistant) },
        // The narrowest window: the Assistant's toolbar actions fold into More, the chat keeps its column.
        SnapshotScene(
            screen: "assistant", state: "minimumWidth", options: connected, sizes: [SnapshotRenderer.minimumSize]
        ) { workspace in
            workspace.go(.assistant)
            for question in SnapshotConversation.questions { workspace.ask(question) }
        },
        // Reminders allowed: reminders join "Needs you" with their checkbox, and New reminder is in the toolbar.
        SnapshotScene(
            screen: "openLoops", state: "remindersAllowed",
            options: SnapshotOptions(
                remindersAuthorized: true, mailRows: SnapshotMail.couple, reminderEntries: SnapshotReminders.some)
        ) { $0.go(.openLoops) },
        SnapshotScene(
            screen: "openLoops", state: "minimumWidth", options: mail(SnapshotMail.heavy, incomplete: true),
            sizes: [SnapshotRenderer.minimumSize]
        ) { $0.go(.openLoops) },
        // The smallest window the app allows (760×540): the composer stays pinned under the answers, and the
        // note's editor keeps its status bar.
        SnapshotScene(
            screen: "assistant", state: "smallestWindow", options: connected, sizes: [SnapshotRenderer.smallestSize]
        ) { workspace in
            workspace.go(.assistant)
            for question in SnapshotConversation.questions { workspace.ask(question) }
        },
        SnapshotScene(screen: "notes", state: "smallestWindow", sizes: [SnapshotRenderer.smallestSize]) {
            $0.openNote(SnapshotVault.longNotePath)
            $0.model.preferences.showNotePreview = true
        },
        // The AI inspector beside Notes: the answers' block Markdown at the inspector's width.
        SnapshotScene(screen: "notes", state: "askAI", options: connected) { workspace in
            workspace.openNote(SnapshotVault.longNotePath)
            for question in SnapshotConversation.questions { workspace.ask(question) }
            workspace.model.navigation.showingAssistantPanel = true
        },
        // The narrowest window: Today's columns stack, the counts go under the date, and every due row keeps its
        // date line, owner, status and action.
        SnapshotScene(
            screen: "today", state: "minimumWidth", options: mail(SnapshotMail.heavy, incomplete: true),
            sizes: [SnapshotRenderer.minimumSize]),
        // First launch: the setup sheet over the main window, through the real hook (no vault, setup not done),
        // down to the smallest window the app allows.
        SnapshotScene(
            screen: "onboarding", state: "welcome", options: firstLaunch,
            sizes: SnapshotRenderer.sizes + [SnapshotRenderer.smallestSize]),
        SnapshotScene(
            screen: "onboarding", state: "vault", options: settingUp(vault: false), onboarding: .vault),
        // The chosen folder shown whole (the fixture vault's long temporary path).
        SnapshotScene(
            screen: "onboarding", state: "vaultChosen", options: settingUp(vault: true), onboarding: .vault),
        SnapshotScene(
            screen: "onboarding", state: "calendar", options: settingUp(vault: true), onboarding: .calendar),
        SnapshotScene(
            screen: "onboarding", state: "calendarAllowed", options: settingUp(vault: true, calendarAuthorized: true),
            onboarding: .calendar),
        SnapshotScene(
            screen: "onboarding", state: "ai", options: settingUp(vault: true), onboarding: .assistant),
    ]

}

extension ScreenSnapshotTests {
    func testRenderEveryScreenInBothAppearances() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let path = environment["DW_SNAPSHOT_DIR"], !path.isEmpty else {
            throw XCTSkip("Set DW_SNAPSHOT_DIR to render screen snapshots.")
        }
        let directory = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        _ = NSApplication.shared
        SnapshotFonts.registerRepositoryFonts()
        let filter = environment["DW_SNAPSHOT_FILTER"].flatMap { $0.isEmpty ? nil : $0 }
        let scale = environment["DW_SNAPSHOT_SCALE"].flatMap(Double.init).map { CGFloat($0) }
        let renderer = SnapshotRenderer(directory: directory, scale: scale)
        if let screen = NSScreen.main {
            print("Snapshot display: \(screen.frame.size), backing scale: \(screen.backingScaleFactor)")
        }

        let selected = Self.scenes.filter { scene in filter.map { scene.name.contains($0) } ?? true }
        XCTAssertFalse(selected.isEmpty, "No scene matches DW_SNAPSHOT_FILTER")
        var written: [String] = []
        for scene in selected {
            let workspace = try SnapshotWorkspace(options: scene.options, testCase: self)
            scene.prepare(workspace)
            if scene.surface == .review { XCTAssertEqual(workspace.model.vaultChanges.pending.count, 1) }
            if scene.screen == "feed", scene.state == "populated" {
                XCTAssertEqual(workspace.model.feed.ranked.count, 2)
            }
            for appearance in SnapshotAppearance.allCases {
                let sizes =
                    environment["DW_SNAPSHOT_DISPLAY_SIZE"] == "1"
                    ? [NSScreen.main?.frame.size ?? SnapshotRenderer.sizes[0]]
                    : scene.sizes ?? SnapshotRenderer.sizes
                for size in sizes {
                    let name = "\(scene.name)-\(appearance.rawValue)-\(Int(size.width))"
                    let window =
                        scene.onboarding.map(workspace.onboardingWindow(at:)) ?? workspace.window(for: scene.surface)
                    try renderer.render(window, name: name, appearance: appearance, size: size)
                    written.append(name)
                }
            }
        }
        print("Wrote \(written.count) snapshots to \(directory.path)")
    }
}

extension ScreenSnapshotTests {
    fileprivate static var connected: SnapshotOptions { SnapshotOptions(assistantConnected: true) }

    /// A first launch: no vault, no tasks, Calendar never asked, no Luuna token, setup not done (the real sheet
    /// opens).
    fileprivate static var firstLaunch: SnapshotOptions {
        SnapshotOptions(
            vault: false, calendarAuthorized: false, luunaConnected: false, tasks: false, onboardingCompleted: false)
    }

    /// Mid-setup, for a page drawn by `SnapshotWorkspace.onboardingWindow(at:)`: setup counts as done so the real
    /// sheet stays closed and only the drawn page shows.
    fileprivate static func settingUp(vault: Bool, calendarAuthorized: Bool = false) -> SnapshotOptions {
        SnapshotOptions(vault: vault, calendarAuthorized: calendarAuthorized, luunaConnected: false, tasks: false)
    }

    fileprivate static func mail(_ rows: [[String]], incomplete: Bool = false) -> SnapshotOptions {
        SnapshotOptions(mailRows: rows, mailIncomplete: incomplete)
    }

}

/// Registers the repository's bundled fonts for this process, as the .app does at launch (the main window uses the
/// system font; the bundled fonts serve the Quick Panel). Nothing is installed system-wide.
enum SnapshotFonts {
    static func registerRepositoryFonts() {
        let folder = SnapshotVault.fixtureRoot
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/Fonts", isDirectory: true)
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for url in files where ["woff2", "woff", "ttf", "otf"].contains(url.pathExtension.lowercased()) {
            _ = CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
    }
}
