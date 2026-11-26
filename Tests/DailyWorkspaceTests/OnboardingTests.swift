import DailyCore
import XCTest

@testable import DailyWorkspace

/// First-launch setup: when it shows, how its pages move, what finishing records, and that it never asks for
/// Reminders or Mail (owner decision 2026-11-15).
@MainActor
final class OnboardingTests: XCTestCase {

    // MARK: When setup shows

    func testGateShowsOnlyWithoutAVaultBeforeSetupIsDone() {
        XCTAssertTrue(OnboardingGate.shouldShow(vaultConfigured: false, completed: false))
        XCTAssertFalse(OnboardingGate.shouldShow(vaultConfigured: false, completed: true))
        XCTAssertFalse(OnboardingGate.shouldShow(vaultConfigured: true, completed: false))
        XCTAssertFalse(OnboardingGate.shouldShow(vaultConfigured: true, completed: true))
        XCTAssertFalse(OnboardingGate.shouldShow(vaultConfigured: false, completed: false, settingsReadable: false))
    }

    func testAFirstLaunchNeedsSetup() {
        let preferences = Preferences(store: InMemorySettings())

        XCTAssertFalse(preferences.onboardingCompleted)
        XCTAssertTrue(preferences.needsOnboarding)
    }

    func testAnExistingInstallWithAVaultNeverSeesSetupAndCountsAsSetUp() throws {
        // A settings file from before setup existed: a vault, and no onboardingCompleted key.
        let store = InMemorySettings()
        store.stored = try JSONDecoder().decode(
            WorkspaceSettings.self, from: Data(#"{"vaultBookmark": "AQI=", "vaultPath": "/Users/me/vault"}"#.utf8))
        XCTAssertFalse(try XCTUnwrap(store.stored).onboardingCompleted)

        let preferences = Preferences(store: store)

        XCTAssertFalse(preferences.needsOnboarding)
        XCTAssertTrue(preferences.onboardingCompleted)
        // Implicit: launching writes nothing; the flag is saved with the next change.
        XCTAssertEqual(store.saveCount, 0)
        preferences.dailyFolder = "250-daily"
        XCTAssertEqual(store.stored?.onboardingCompleted, true)
    }

    func testAVaultThatNeedsAccessAgainStillNeverShowsSetup() {
        // The bookmark is unresolvable bytes, as for a vault that moved or lost its permission.
        let store = InMemorySettings()
        store.stored = WorkspaceSettings(vaultBookmark: Data([0xFF]))
        let model = AppModel(dependencies: .test(settings: store))

        XCTAssertEqual(model.vaultSession.state, .needsReauthorization)
        XCTAssertFalse(model.preferences.needsOnboarding)
    }

    func testUnreadableSettingsAreAnExistingInstallAndNeverShowSetup() {
        // settings.json exists but cannot be read: defaults are used and nothing is saved, so setup would return on
        // every launch and nothing chosen in it would stick.
        let store = InMemorySettings()
        store.loadError = TestFailure("settings.json is not valid JSON")
        let preferences = Preferences(store: store)

        XCTAssertFalse(preferences.settingsReadable)
        XCTAssertFalse(preferences.onboardingCompleted)
        XCTAssertFalse(preferences.needsOnboarding)
    }

    func testFinishedSetupStaysFinishedAcrossLaunches() {
        let store = InMemorySettings()
        let preferences = Preferences(store: store)

        preferences.onboardingCompleted = true

        XCTAssertEqual(store.stored?.onboardingCompleted, true)
        XCTAssertFalse(Preferences(store: store).needsOnboarding)
    }

    func testChoosingAVaultDuringSetupEndsTheNeedForIt() throws {
        let model = AppModel(dependencies: .test())
        XCTAssertTrue(model.preferences.needsOnboarding)

        model.useVault(at: try makeTemporaryVault(self))

        XCTAssertFalse(model.preferences.needsOnboarding)
    }

    // MARK: Pages

    func testContinueAndBackWalkThePagesInOrder() {
        let recorder = OnboardingRecorder()
        let flow = OnboardingFlow(actions: recorder.actions)

        XCTAssertEqual(flow.step, .welcome)
        XCTAssertTrue(flow.isFirstStep)
        XCTAssertEqual(flow.position, "Step 1 of 4")
        flow.back()
        XCTAssertEqual(flow.step, .welcome)

        flow.advance()
        XCTAssertEqual(flow.step, .vault)
        flow.advance()
        XCTAssertEqual(flow.step, .calendar)
        flow.back()
        XCTAssertEqual(flow.step, .vault)
        flow.advance()
        flow.advance()
        XCTAssertEqual(flow.step, .assistant)
        XCTAssertTrue(flow.isLastStep)
        XCTAssertEqual(flow.position, "Step 4 of 4")
        XCTAssertNil(flow.exit)
        XCTAssertTrue(recorder.exits.isEmpty)

        flow.advance()
        XCTAssertEqual(flow.exit, .today)
        XCTAssertEqual(recorder.exits, [.today])
    }

    func testSetupEndsOnceWhicheverButtonEndsIt() {
        let recorder = OnboardingRecorder()
        let flow = OnboardingFlow(actions: recorder.actions, step: .calendar)

        flow.skip()
        flow.skip()
        flow.openAISettings()
        flow.advance()

        XCTAssertEqual(flow.exit, .today)
        XCTAssertEqual(recorder.exits, [.today])
    }

    func testEachPageActionReachesOnlyItsOwnAction() async {
        let recorder = OnboardingRecorder()
        let flow = OnboardingFlow(actions: recorder.actions, step: .vault)

        flow.chooseVault()
        await flow.requestCalendarAccess()
        flow.openCalendarPrivacySettings()

        XCTAssertEqual(recorder.calls, ["chooseVault", "requestCalendarAccess", "openCalendarPrivacySettings"])
        XCTAssertFalse(flow.isRequestingCalendar)
        XCTAssertNil(flow.exit)
        XCTAssertEqual(flow.step, .vault)
    }

    // MARK: Finishing

    func testFinishRecordsSetupAndShowsTheMainWindowOnToday() {
        let store = InMemorySettings()
        let model = AppModel(dependencies: .test(settings: store))
        model.navigation.section = .calendar
        let flow = OnboardingFlow(actions: .workspace(model, chooseVault: {}), step: .assistant)

        flow.advance()

        XCTAssertEqual(flow.exit, .today)
        XCTAssertTrue(model.preferences.onboardingCompleted)
        XCTAssertEqual(store.stored?.onboardingCompleted, true)
        XCTAssertEqual(model.navigation.section, .today)
        XCTAssertFalse(model.navigation.showingSettings)
    }

    func testSkipRecordsSetupAndShowsToday() {
        let model = AppModel(dependencies: .test())
        let flow = OnboardingFlow(actions: .workspace(model, chooseVault: {}))

        flow.skip()

        XCTAssertTrue(model.preferences.onboardingCompleted)
        XCTAssertFalse(model.preferences.needsOnboarding)
        XCTAssertEqual(model.navigation.section, .today)
        XCTAssertFalse(model.navigation.showingSettings)
    }

    func testOpenAISettingsRecordsSetupAndShowsSettingsAIOverToday() {
        let model = AppModel(dependencies: .test())
        model.navigation.section = .notes
        let flow = OnboardingFlow(actions: .workspace(model, chooseVault: {}), step: .assistant)

        flow.openAISettings()

        XCTAssertEqual(flow.exit, .aiSettings)
        XCTAssertTrue(model.preferences.onboardingCompleted)
        XCTAssertTrue(model.navigation.showingSettings)
        XCTAssertEqual(model.navigation.settingsTab, .ai)
        // Back (or Esc) from Settings returns to Today.
        XCTAssertEqual(model.navigation.section, .today)
        // The Assistant stays off: setup only points to Settings.
        XCTAssertFalse(model.preferences.assistantEnabled)
    }

    // MARK: Sources setup may touch

    func testSetupNeverRequestsRemindersOrMailAndAsksCalendarOnlyWhenAsked() async throws {
        let reminders = FakeReminderStore()
        reminders.authorization = .notRequested
        let calendar = FakeCalendarStore()
        calendar.authorization = .notRequested
        let mail = FakeMailResponseSource(.data(rows: [], incomplete: false))
        var dependencies = AppModel.Dependencies.test(reminderStore: reminders, calendarStore: calendar)
        dependencies.makeMail = { MailOpenLoopReader(enabled: $0, responseSource: mail) }
        let model = AppModel(dependencies: dependencies)
        let vault = try makeTemporaryVault(self)
        let flow = OnboardingFlow(actions: .workspace(model, chooseVault: { model.useVault(at: vault) }))

        // Every page, and every action each page offers that stays inside the app.
        flow.advance()
        flow.chooseVault()
        flow.advance()
        XCTAssertEqual(calendar.authorization, .notRequested, "Calendar is asked only by Allow access…")
        await flow.requestCalendarAccess()
        flow.advance()
        flow.openAISettings()
        await model.openLoops.refresh()

        XCTAssertEqual(calendar.authorization, .authorized)
        XCTAssertEqual(model.calendar.status, .authorized)
        XCTAssertEqual(reminders.authorization, .notRequested)
        XCTAssertEqual(model.reminders.status, .notRequested)
        XCTAssertFalse(model.preferences.mailEnabled)
        XCTAssertFalse(model.openLoops.mailEnabled)
        XCTAssertEqual(mail.reads, 0)
        XCTAssertTrue(model.preferences.onboardingCompleted)
        guard case .available(let chosen) = model.vaultSession.state else {
            return XCTFail("The vault chosen in setup should be open: \(model.vaultSession.state)")
        }
        XCTAssertEqual(chosen.resolvingSymlinksInPath().path, vault.resolvingSymlinksInPath().path)
    }

    // MARK: Words

    func testCalendarCopyGivesTheReasonForEveryState() {
        XCTAssertEqual(
            OnboardingCopy.calendar(.notRequested), "macOS asks once before the app can read your calendars.")
        XCTAssertEqual(OnboardingCopy.calendar(.authorized), "Your events appear in Today and Calendar.")
        for status in [PermissionStatus.denied, .restricted, .unavailable] {
            XCTAssertEqual(OnboardingCopy.calendar(status), CalendarAccess.banner(for: status)?.message)
        }
    }

    func testFootnotesPointToWhereEachChoiceChangesLater() {
        XCTAssertEqual(
            OnboardingCopy.calendarFootnote(.notRequested),
            "Optional. You can allow access later in Settings → Permissions.")
        XCTAssertEqual(
            OnboardingCopy.calendarFootnote(.authorized), "You can review this access later in Settings → Permissions.")
        XCTAssertEqual(
            OnboardingCopy.vaultFootnote(.notConfigured), "You can also choose it later in Settings → Vault.")
        XCTAssertEqual(
            OnboardingCopy.vaultFootnote(.available(URL(fileURLWithPath: "/Users/me/vault"))),
            "You can choose a different vault later in Settings → Vault.")
    }

    func testAssistantCopyNamesWhereQuestionsWouldGoAndIsNeverGreen() {
        XCTAssertTrue(OnboardingCopy.assistantDisclosure(for: .anthropic).hasSuffix("are sent to Anthropic."))
        XCTAssertTrue(
            OnboardingCopy.assistantDisclosure(for: .openRouter).hasSuffix(
                "are sent to OpenRouter and its selected model provider."))
        XCTAssertEqual(OnboardingCopy.assistantStatus(enabled: false), "Off")
        XCTAssertEqual(OnboardingCopy.assistantStatus(enabled: true), "On")
    }
}

/// Records which of setup's actions ran, in order.
@MainActor
private final class OnboardingRecorder {
    var calls: [String] = []
    var exits: [OnboardingFlow.Exit] = []

    var actions: OnboardingActions {
        OnboardingActions(
            chooseVault: { self.calls.append("chooseVault") },
            requestCalendarAccess: { self.calls.append("requestCalendarAccess") },
            openCalendarPrivacySettings: { self.calls.append("openCalendarPrivacySettings") },
            complete: { self.exits.append($0) })
    }
}
