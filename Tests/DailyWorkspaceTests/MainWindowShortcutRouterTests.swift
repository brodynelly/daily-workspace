import DailyCore
import XCTest

@testable import DailyWorkspace

/// The window's own shortcut routing for keys no menu item carries: Previous/Next week and Stop keep working
/// when a narrow window folds their toolbar buttons into More, and typing is never taken.
@MainActor
final class MainWindowShortcutRouterTests: XCTestCase {
    private func binding(_ key: String, _ modifiers: ShortcutModifiers = []) -> ShortcutBinding {
        ShortcutBinding(ShortcutStroke(key, modifiers: modifiers))
    }

    /// Previous/Next week and Stop live on toolbar buttons that a narrow window folds into More, so their
    /// one-key bindings are routed whatever the toolbar shows, and only where they apply.
    func testWeekAndStopSingleKeysWorkWithoutTheirToolbarButtons() throws {
        let preferences = Preferences(store: InMemorySettings())
        let router = MainWindowShortcutRouter()
        let previous = ShortcutStroke("leftArrow", modifiers: .command)
        let next = ShortcutStroke("rightArrow", modifiers: .command)
        XCTAssertEqual(
            router.accept(previous, preferences: preferences, activeSection: .calendar),
            .action("calendar.previousWeek"))
        XCTAssertEqual(
            router.accept(next, preferences: preferences, activeSection: .calendar), .action("calendar.nextWeek"))
        XCTAssertEqual(router.accept(previous, preferences: preferences, activeSection: .today), .unhandled)
        XCTAssertEqual(router.accept(previous, preferences: preferences, activeSection: nil), .unhandled, "Settings")
        XCTAssertEqual(
            router.accept(
                ShortcutStroke(".", modifiers: .command), preferences: preferences, activeSection: .assistant),
            .action("assistant.stop"))

        try KeyboardShortcutCatalog.set(binding("[", .command), for: "calendar.previousWeek", preferences: preferences)
            .get()
        XCTAssertEqual(
            router.accept(ShortcutStroke("[", modifiers: .command), preferences: preferences, activeSection: .calendar),
            .action("calendar.previousWeek"), "a rebinding is routed too")
        XCTAssertEqual(router.accept(previous, preferences: preferences, activeSection: .calendar), .unhandled)
    }

    /// While text has focus, only Stop on a ⌘ or ⌃ key is routed; arrows and letters stay with the text.
    func testOnlyStopIsRoutedWhileTyping() throws {
        let preferences = Preferences(store: InMemorySettings())
        let router = MainWindowShortcutRouter()
        let stop = ShortcutStroke(".", modifiers: .command)
        XCTAssertEqual(
            router.accept(stop, preferences: preferences, activeSection: .assistant, textInputFocused: true),
            .action("assistant.stop"))
        XCTAssertEqual(
            router.accept(
                ShortcutStroke("leftArrow", modifiers: .command), preferences: preferences, activeSection: .calendar,
                textInputFocused: true),
            .unhandled, "⌘← moves the caret in text")
        XCTAssertEqual(
            router.accept(ShortcutStroke("g"), preferences: preferences, textInputFocused: true), .unhandled,
            "no Go chord starts while typing")
        XCTAssertNil(router.pendingHint)
        XCTAssertEqual(
            router.accept(stop, preferences: preferences, activeSection: .today, textInputFocused: true), .unhandled,
            "Stop applies only where the conversation shows")

        try KeyboardShortcutCatalog.set(binding("x"), for: "assistant.stop", preferences: preferences).get()
        XCTAssertEqual(
            router.accept(
                ShortcutStroke("x"), preferences: preferences, activeSection: .assistant, textInputFocused: true),
            .unhandled, "a plain letter is typed, never taken")
    }
}
