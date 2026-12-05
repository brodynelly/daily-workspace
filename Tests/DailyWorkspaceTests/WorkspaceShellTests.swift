import DailyCore
import XCTest

@testable import DailyWorkspace

/// The native shell's state: the sidebar selection (six screens and Settings) and the window's one inspector
/// column (the AI conversation or a screen's own content).
@MainActor
final class WorkspaceShellTests: XCTestCase {
    func testSidebarSelectionIsTheScreenOrSettings() {
        let navigation = AppNavigation()
        navigation.section = .calendar
        XCTAssertEqual(navigation.sidebarSelection, .section(.calendar))

        navigation.sidebarSelection = .settings
        XCTAssertTrue(navigation.showingSettings)
        XCTAssertEqual(navigation.section, .calendar, "Settings keeps the screen to return to")
        XCTAssertEqual(navigation.sidebarSelection, .settings)

        navigation.sidebarSelection = .section(.calendar)
        XCTAssertFalse(navigation.showingSettings, "Choosing the current screen still leaves Settings")
        XCTAssertEqual(navigation.sidebarSelection, .section(.calendar))
    }

    func testTheInspectorShowsEitherTheAssistantOrTheScreensContent() {
        let navigation = AppNavigation()
        navigation.section = .notes
        let backlinks = navigation.inspectorToggle(.backlinks)

        navigation.showingAssistantPanel = true
        XCTAssertTrue(navigation.inspectorShown)
        XCTAssertFalse(backlinks.wrappedValue)

        backlinks.wrappedValue = true
        XCTAssertEqual(navigation.screenInspector, .backlinks)
        XCTAssertFalse(navigation.showingAssistantPanel, "Backlinks replace the AI conversation")
        XCTAssertTrue(navigation.inspectorShown)

        navigation.showingAssistantPanel = true
        XCTAssertNil(navigation.screenInspector, "Ask AI replaces the screen's content")

        navigation.closeInspector()
        XCTAssertFalse(navigation.inspectorShown)
    }

    func testAScreensInspectorClosesWhenTheScreenChangesAndNeverShowsOverSettings() {
        let navigation = AppNavigation()
        navigation.section = .notes
        navigation.screenInspector = .backlinks

        navigation.showSettings()
        XCTAssertFalse(navigation.inspectorShown)
        XCTAssertFalse(navigation.inspectorToggle(.backlinks).wrappedValue)
        navigation.closeSettings()
        XCTAssertTrue(navigation.inspectorShown)

        navigation.section = .today
        XCTAssertNil(navigation.screenInspector)
        XCTAssertFalse(navigation.inspectorShown)

        navigation.showingAssistantPanel = true
        navigation.section = .projects
        XCTAssertTrue(navigation.showingAssistantPanel, "The AI conversation follows the window across screens")
    }

    func testNavigatingWithinTheSameScreenKeepsItsInspector() {
        let navigation = AppNavigation()
        navigation.section = .notes
        navigation.screenInspector = .backlinks

        // Opening a note from Backlinks or the Recent menu sets the section to Notes again.
        navigation.section = .notes
        XCTAssertEqual(navigation.screenInspector, .backlinks, "Same-screen navigation keeps Backlinks open")

        navigation.showSettings()
        navigation.section = .notes
        XCTAssertFalse(navigation.showingSettings, "Choosing the current screen still leaves Settings")
        XCTAssertEqual(navigation.screenInspector, .backlinks)

        navigation.section = .calendar
        XCTAssertNil(navigation.screenInspector, "Another screen closes it")
    }

    func testAskAIIsHiddenOverSettingsAndOnTheAssistantScreen() {
        let navigation = AppNavigation()
        navigation.section = .today
        navigation.showingAssistantPanel = true
        XCTAssertTrue(navigation.askAIAvailable)
        XCTAssertTrue(navigation.assistantInspectorShown)

        navigation.section = .assistant
        XCTAssertFalse(navigation.askAIAvailable, "The Assistant screen is the conversation itself")
        XCTAssertFalse(navigation.assistantInspectorShown)
        XCTAssertFalse(navigation.inspectorShown)

        // The conversation details still use the inspector there.
        navigation.screenInspector = .conversationDetails
        XCTAssertTrue(navigation.inspectorShown)
        navigation.screenInspector = nil

        navigation.section = .projects
        navigation.showingAssistantPanel = true
        navigation.showSettings()
        XCTAssertFalse(navigation.askAIAvailable)
        XCTAssertFalse(navigation.inspectorShown)
        navigation.closeSettings()
        XCTAssertTrue(navigation.assistantInspectorShown, "Back from Settings brings the AI conversation back")
    }

    func testTheInspectorHidesTheSidebarInANarrowWindowUnlessThePersonShowsIt() {
        var fitting = SidebarFitting()
        XCTAssertNil(fitting.fit(.all, inspector: false, narrow: true))
        XCTAssertEqual(fitting.fit(.all, inspector: true, narrow: true), .detailOnly, "The inspector makes room")
        XCTAssertEqual(fitting.fit(.detailOnly, inspector: true, narrow: false), .all, "A wider window has room")

        XCTAssertEqual(fitting.fit(.all, inspector: true, narrow: true), .detailOnly)
        fitting.personChose(.all, inspector: true)
        XCTAssertNil(
            fitting.fit(.all, inspector: true, narrow: true), "A sidebar the person showed is not hidden again")
        XCTAssertNil(fitting.fit(.all, inspector: false, narrow: true), "Closing the inspector leaves it shown")
        XCTAssertEqual(
            fitting.fit(.all, inspector: true, narrow: true), .detailOnly, "The next inspector makes room again")
        XCTAssertEqual(fitting.fit(.detailOnly, inspector: false, narrow: true), .all, "and gives it back")

        fitting.personChose(.detailOnly, inspector: false)
        XCTAssertNil(fitting.fit(.detailOnly, inspector: true, narrow: true))
        XCTAssertNil(fitting.fit(.detailOnly, inspector: false, narrow: true), "A sidebar the person hid stays hidden")
    }

    func testTheToolbarGivesWayInOrderAsTheWindowNarrows() {
        let sidebar = Metrics.sidebarIdealWidth
        XCTAssertEqual(ToolbarFit(windowWidth: 0, sidebarWidth: sidebar), .wide, "Before the first layout")
        XCTAssertEqual(ToolbarFit(windowWidth: 1440, sidebarWidth: sidebar), .wide)
        XCTAssertEqual(ToolbarFit(windowWidth: 1100, sidebarWidth: sidebar), .regular, "A shorter Go to… field")
        XCTAssertEqual(ToolbarFit(windowWidth: 860, sidebarWidth: sidebar), .compact, "Go to… as an icon")
        XCTAssertEqual(ToolbarFit(windowWidth: 760, sidebarWidth: sidebar), .narrow, "Screen actions fold into More")
        XCTAssertEqual(
            ToolbarFit(windowWidth: 760, sidebarWidth: nil), .compact,
            "With the sidebar hidden only the traffic lights and the toggle take room")
        XCTAssertLessThan(ToolbarFit.wide, ToolbarFit.narrow)
    }

    func testAGoChordSaysWhichKeysCanFollow() {
        let preferences = Preferences(store: InMemorySettings())
        let router = MainWindowShortcutRouter()
        XCTAssertEqual(router.accept(ShortcutStroke("g"), preferences: preferences, at: 10), .waiting)
        XCTAssertEqual(router.pendingHint, "Go to: T P O N C A F", "Words, not only the accent colour")
        XCTAssertNotEqual(router.pendingHint, "Go to…", "Distinct from the idle field")
        router.reset()
        XCTAssertNil(router.pendingHint)

        XCTAssertEqual(
            MainWindowShortcutRouter.hint(for: [
                ("goChord.today", ShortcutStroke("t")), ("calendar.nextWeek", ShortcutStroke("w")),
            ]),
            "Next key: T W")
    }

    func testButtonsTakeTheEnvironmentsControlSizeUnlessFixed() {
        XCTAssertNil(WorkspaceButtonStyle.secondary.size, "`.controlSize(.small)` on a row reaches the buttons")
        XCTAssertNil(WorkspaceButtonStyle.primary.size)
        XCTAssertEqual(WorkspaceButtonStyle.workspace(.quiet, size: .small).size, .small)
    }

    func testTheSidebarFooterHasRoomForTwoRowsAtEveryIconSize() {
        // macOS 26 row heights measured in the snapshot harness: small about 25, medium 32, large 40.
        XCTAssertGreaterThanOrEqual(WorkspaceSidebar.footerHeight(.small), 2 * 25)
        XCTAssertGreaterThanOrEqual(WorkspaceSidebar.footerHeight(.medium), 2 * 32)
        XCTAssertGreaterThanOrEqual(WorkspaceSidebar.footerHeight(.large), 2 * 40)
    }

    func testTheSidebarToggleIsAMenuShortcutAndRebindable() {
        let preferences = Preferences(store: InMemorySettings())
        let binding = KeyboardShortcutCatalog.binding(for: "sidebar.toggle", preferences: preferences)
        XCTAssertEqual(binding.map { KeyboardShortcutCatalog.label(for: $0) }, "⌃⌘S")
        XCTAssertNotNil(binding?.menuShortcut, "View › Hide Sidebar carries it, so it works in text views too")
    }

    func testTypeRolesUseTheSystemFontOnly() {
        for role in TextRole.allCases where role != .mono && role != .monoCaption {
            XCTAssertEqual(role.family, .text, "\(role)")
        }
    }
}

/// The Open Loops sidebar badge counts only what needs you, and only when the count is exact.
@MainActor
extension OpenLoopsStoreTests {
    private static let flaggedAndUnread: [[String]] = [
        ["<flagged@mail.example>", "Invoice", MailOpenLoopReader.appleScriptFlagged],
        ["<unread@mail.example>", "Newsletter", MailOpenLoopReader.appleScriptUnread],
    ]

    func testBadgeCountsOpenLocalTasksRemindersAndFlaggedMailNeverUnread() async throws {
        let mail = FakeMailResponseSource(.data(rows: Self.flaggedAndUnread, incomplete: false))
        let store = makeStore(root: nil, mailEnabled: true, mail: mail)

        await store.refresh()

        // Two open local tasks (the completed one is not counted), two reminders, one flagged message.
        XCTAssertEqual(store.needsYouCount, 5)
    }

    func testBadgeHidesWhenMailWasCappedOrNotReadYet() async throws {
        let capped = FakeMailResponseSource(.data(rows: Self.flaggedAndUnread, incomplete: true))
        let store = makeStore(root: nil, mailEnabled: true, mail: capped)
        XCTAssertNil(store.needsYouCount, "Mail is opted in but has not been read")

        await store.refresh()
        XCTAssertEqual(store.observations[.mail]?.state.isReadable, true)
        XCTAssertNil(store.needsYouCount, "A capped Mail read cannot give an exact count")
    }

    func testBadgeCountsOnlyThisStoresSources() {
        // The badge counts `authorities`. If Open Loops starts listing Luuna items (or anything else), count them
        // in `needsYouCount` too, then update this list.
        XCTAssertEqual(OpenLoopsStore.authorities, [.local, .reminders, .mail])
    }

    func testBadgeLeavesOutSourcesThatAreNotConnected() async throws {
        let store = makeStore(root: nil, mailEnabled: false)

        await store.refresh()

        XCTAssertEqual(store.observations[.mail]?.state, .unauthorized)
        XCTAssertEqual(store.needsYouCount, 4, "Mail off adds nothing; local tasks and reminders still count")
    }
}
