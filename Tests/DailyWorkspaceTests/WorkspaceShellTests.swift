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

    func testTheSidebarToggleIsAMenuShortcutAndRebindable() {
        let preferences = Preferences(store: InMemorySettings())
        let binding = KeyboardShortcutCatalog.binding(for: "sidebar.toggle", preferences: preferences)
        XCTAssertEqual(binding.map { KeyboardShortcutCatalog.label(for: $0) }, "⌃⌘S")
        XCTAssertNotNil(binding?.menuShortcut, "View › Hide Sidebar carries it, so it works in text views too")
    }

    func testTypeRolesUseTheSystemFontOnly() {
        for role in TextRole.allCases where role != .mono {
            XCTAssertEqual(role.family, .text, "\(role)")
        }
    }
}

/// The Open Loops sidebar badge counts only what needs you, and only when the count is exact.
@MainActor
extension OpenLoopsStoreTests {
    private static let flaggedAndUnread: [[String]] = [
        ["<flagged@mail.example>", "Invoice", MailOpenLoopReader.flaggedStatus],
        ["<unread@mail.example>", "Newsletter", MailOpenLoopReader.unreadStatus],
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

    func testBadgeLeavesOutSourcesThatAreNotConnected() async throws {
        let store = makeStore(root: nil, mailEnabled: false)

        await store.refresh()

        XCTAssertEqual(store.observations[.mail]?.state, .unauthorized)
        XCTAssertEqual(store.needsYouCount, 4, "Mail off adds nothing; local tasks and reminders still count")
    }
}
