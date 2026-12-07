import DailyCore
import SwiftUI
import XCTest

@testable import DailyWorkspace

/// Settings, Capture and the command palette after the move to native forms, sheets and lists: the layout helpers,
/// and the words and choices each state still produces (the restyle must not change them).
@MainActor
final class SettingsLayoutTests: XCTestCase {
    // MARK: Settings

    func testSettingsTabsKeepTheirOrderAndTitles() {
        XCTAssertEqual(
            SettingsTab.allCases.map(\.title), ["Vault", "Editor", "Keyboard", "AI", "Luuna", "Permissions"])
    }

    func testSettingsFormCentresAColumnAndNeverAddsMarginWhenNarrow() {
        let width = SettingsForm<EmptyView>.columnWidth
        XCTAssertEqual(SettingsForm<EmptyView>.sideMargin(for: width + 400), 200)
        XCTAssertEqual(SettingsForm<EmptyView>.sideMargin(for: width), 0)
        // The detail column of the narrowest window (760 less the sidebar).
        XCTAssertEqual(SettingsForm<EmptyView>.sideMargin(for: 550), 0)
    }

    func testMailPermissionWordsForEveryState() {
        let permission = { (enabled: Bool, state: SourceState?) in
            PermissionsSettingsView.mailPermission(enabled: enabled, state: state)
        }
        XCTAssertEqual(permission(false, .populated).label, "Not checked")
        XCTAssertEqual(permission(true, nil).label, "Not checked")
        for state: SourceState in [.empty, .populated, .partial(issues: [])] {
            XCTAssertEqual(permission(true, state).label, "Allowed")
            XCTAssertEqual(permission(true, state).tone, .success, "Green only once macOS allowed the read")
        }
        XCTAssertEqual(permission(true, .unauthorized).label, "Not allowed")
        XCTAssertEqual(permission(true, .unauthorized).tone, .attention)
        for state: SourceState in [.unsupported, .unavailable(reason: "x"), .uninitialized, .refused(reason: "x")] {
            XCTAssertEqual(permission(true, state).label, "Unknown")
            XCTAssertEqual(permission(true, state).tone, .neutral)
        }
    }

    func testMailSourceKeepsBlockedDistinctFromEmpty() {
        let source = { (state: SourceState?) in
            PermissionsSettingsView.mailSource(enabled: true, state: state, count: 3)
        }
        XCTAssertEqual(PermissionsSettingsView.mailSource(enabled: false, state: .populated, count: 3).label, "Off")
        XCTAssertEqual(source(nil).label, "Not read")
        XCTAssertEqual(source(.empty).label, "No matching messages")
        XCTAssertEqual(source(.populated).label, "3 messages")
        XCTAssertEqual(source(.partial(issues: [])).label, "Partial read")
        XCTAssertEqual(source(.unauthorized).label, "Access not allowed")
        XCTAssertEqual(source(.unauthorized).tone, .attention)
        XCTAssertEqual(source(.unavailable(reason: "x")).label, "Unavailable")
        XCTAssertEqual(source(.uninitialized).label, "Not set up")
        XCTAssertEqual(source(.unsupported).label, "Unsupported")
        XCTAssertEqual(source(.refused(reason: "x")).label, "Not read")
        XCTAssertNotEqual(source(.empty).label, source(.unauthorized).label)
    }

    func testMailPermissionExplainsWhyItIsUnchecked() {
        XCTAssertEqual(
            PermissionsSettingsView.mailPermissionDescription(enabled: false, state: nil),
            "Mail is off; no Automation permission is requested.")
        XCTAssertEqual(
            PermissionsSettingsView.mailPermissionDescription(enabled: true, state: nil),
            "No Mail read has been requested yet; Automation access has not been checked.")
    }

    func testAssistantSettingsNameWhereQuestionsAndKeysGo() {
        XCTAssertTrue(AIAssistantSettingsPage.enableDescription(for: .anthropic).hasSuffix("sent to Anthropic."))
        XCTAssertTrue(
            AIAssistantSettingsPage.enableDescription(for: .openRouter).hasSuffix(
                "OpenRouter and its selected model provider."))
        XCTAssertTrue(
            AIAssistantSettingsPage.keyFooter(for: .anthropic).hasPrefix("Stored only in the macOS Keychain."))
        XCTAssertTrue(AIAssistantSettingsPage.keyFooter(for: .openRouter).contains("never in a file or the vault"))
    }

    // MARK: Keyboard

    func testShortcutSearchMatchesTitleGroupIdAndKeys() {
        let preferences = Preferences(store: InMemorySettings())
        let navigation = KeyboardShortcutsSettingsView.rows(in: "Navigation", matching: "", preferences: preferences)
        XCTAssertEqual(
            navigation.map(\.id), KeyboardShortcutCatalog.definitions.filter { $0.group == "Navigation" }.map(\.id))
        let byTitle = KeyboardShortcutsSettingsView.rows(
            in: "Navigation", matching: "calendar", preferences: preferences)
        XCTAssertTrue(byTitle.contains { $0.id == "go.calendar" })
        XCTAssertTrue(byTitle.allSatisfy { $0.group == "Navigation" })
        let byID = KeyboardShortcutsSettingsView.rows(in: "Navigation", matching: "goChord", preferences: preferences)
        XCTAssertTrue(byID.contains { $0.id == "goChord.today" })
        XCTAssertTrue(
            KeyboardShortcutsSettingsView.rows(in: "Navigation", matching: "zzz-nothing", preferences: preferences)
                .isEmpty)
    }

    func testEveryShortcutGroupIsListed() {
        let listed = Set(KeyboardShortcutsSettingsView.groups)
        XCTAssertEqual(Set(KeyboardShortcutCatalog.definitions.map(\.group)).subtracting(listed), [])
    }

    func testASequenceReadsAsItsStrokesJoinedByThen() {
        let sequence = ShortcutBinding(ShortcutStroke("g"), ShortcutStroke("t"))
        let first = KeyboardShortcutCatalog.label(for: ShortcutBinding(ShortcutStroke("g")))
        let second = KeyboardShortcutCatalog.label(for: ShortcutBinding(ShortcutStroke("t")))
        XCTAssertEqual(KeyboardShortcutsSettingsView.keysText(sequence), "\(first) then \(second)")
        let single = ShortcutBinding(ShortcutStroke("k", modifiers: .command))
        XCTAssertEqual(KeyboardShortcutsSettingsView.keysText(single), KeyboardShortcutCatalog.label(for: single))
    }

    // MARK: Capture

    func testCaptureCommitsAtOnceOnlyForLocalTasksAndTodaysNote() {
        XCTAssertEqual(AppModel.CaptureDestination.task.commitTitle, "Capture")
        XCTAssertEqual(AppModel.CaptureDestination.note.commitTitle, "Capture")
        XCTAssertEqual(AppModel.CaptureDestination.quickNotes.commitTitle, "Review…")
        XCTAssertEqual(AppModel.CaptureDestination.inbox.commitTitle, "Review…")
        XCTAssertEqual(AppModel.CaptureDestination.allCases.filter(\.needsReview), [.quickNotes, .inbox])
    }

    func testEveryCaptureDestinationSaysWhereItSaves() {
        for destination in AppModel.CaptureDestination.allCases {
            XCTAssertFalse(destination.hint.isEmpty)
            XCTAssertFalse(destination.captureSymbol.isEmpty)
        }
        XCTAssertTrue(
            AppModel.CaptureDestination.quickNotes.hint.contains("02-areas/personal-development/quick-notes.md"))
        XCTAssertTrue(AppModel.CaptureDestination.inbox.hint.contains("00-inbox/"))
        XCTAssertEqual(AppModel.CaptureDestination.task.fieldLabel, "Task")
        XCTAssertEqual(AppModel.CaptureDestination.note.fieldLabel, "Note")
    }

    // MARK: Command palette

    func testPaletteListsScreensBeforeActionsWithOneFlatIndex() {
        let commands = PaletteSection.matching("", isEnabled: { _ in true })
        XCTAssertEqual(commands, AppCommand.paletteCommands)
        let sections = PaletteSection.sections(for: commands)
        XCTAssertEqual(sections.map(\.title), ["Go to", "Actions"])
        XCTAssertEqual(sections[0].rows.count, AppSection.allCases.count)
        XCTAssertEqual(sections.flatMap(\.rows).map(\.index), Array(commands.indices))
        XCTAssertEqual(sections.flatMap(\.rows).map(\.command), commands)
    }

    func testPaletteFiltersCaseInsensitivelyAndLeavesOutDisabledCommands() {
        let notes = PaletteSection.matching("NOTES", isEnabled: { _ in true })
        XCTAssertTrue(notes.contains(.go(.notes)))
        XCTAssertTrue(notes.allSatisfy { $0.paletteTitle.localizedCaseInsensitiveContains("notes") })
        let enabledScreensOnly = PaletteSection.matching(
            "", isEnabled: { if case .go = $0 { return true } else { return false } })
        XCTAssertEqual(PaletteSection.sections(for: enabledScreensOnly).map(\.title), ["Go to"])
        XCTAssertTrue(PaletteSection.sections(for: []).isEmpty)
    }
}
