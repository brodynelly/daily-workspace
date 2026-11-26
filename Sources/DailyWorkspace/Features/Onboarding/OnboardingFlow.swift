import SwiftUI

/// When first-launch setup appears: only while no vault has ever been chosen and setup was never finished or
/// skipped. An install with a vault (even one whose folder needs access again) never sees it, and neither does one
/// whose settings file exists but cannot be read: that is an existing install, and nothing chosen in setup could be
/// saved.
enum OnboardingGate {
    static func shouldShow(vaultConfigured: Bool, completed: Bool, settingsReadable: Bool = true) -> Bool {
        settingsReadable && !vaultConfigured && !completed
    }
}

extension Preferences {
    /// Whether this launch should open first-launch setup (`OnboardingGate`). Read once, when the main window
    /// appears: choosing a vault during setup must not close it.
    var needsOnboarding: Bool {
        OnboardingGate.shouldShow(
            vaultConfigured: vaultBookmark != nil, completed: onboardingCompleted, settingsReadable: settingsReadable)
    }
}

/// Everything setup can do. There is deliberately no Reminders or Mail member: setup never asks for them (owner
/// decision 2026-11-15); they stay user-initiated in Settings › Permissions.
struct OnboardingActions {
    /// The existing security-scoped bookmark chooser (`AppModel.chooseVault`).
    var chooseVault: @MainActor () -> Void
    /// The existing Calendar request (`CalendarService.requestAccess`), only in response to the person's click.
    var requestCalendarAccess: @MainActor () async -> Void
    /// Privacy & Security → Calendars, for access that was denied or restricted.
    var openCalendarPrivacySettings: @MainActor () -> Void
    /// Records setup as done and shows the main window on Today, or on Settings › AI.
    var complete: @MainActor (OnboardingFlow.Exit) -> Void

    /// The app's own actions. `chooseVault` is replaceable only so tests never open an `NSOpenPanel`.
    @MainActor
    static func workspace(_ model: AppModel, chooseVault: (@MainActor () -> Void)? = nil) -> OnboardingActions {
        OnboardingActions(
            chooseVault: chooseVault ?? { model.chooseVault() },
            requestCalendarAccess: { await model.calendar.requestAccess() },
            openCalendarPrivacySettings: { SystemSettingsPane.calendars.open() },
            complete: { exit in
                model.preferences.onboardingCompleted = true
                // Choosing a section also leaves Settings, so Back from Settings › AI returns to Today.
                model.navigation.section = .today
                if exit == .aiSettings { model.navigation.showSettings(tab: .ai) }
            })
    }
}

/// First-launch setup: four pages (welcome, vault, Calendar, AI assistant), Back and Continue between them, and
/// Skip to finish early. Only `finish` records setup as done, so a window closed mid-setup offers it again.
@MainActor
final class OnboardingFlow: ObservableObject, Identifiable {
    enum Step: Int, CaseIterable {
        case welcome, vault, calendar, assistant

        /// The page's name, for the page indicator's accessibility value.
        var title: String {
            switch self {
            case .welcome: return "Welcome"
            case .vault: return "Vault"
            case .calendar: return "Calendar"
            case .assistant: return "AI assistant"
            }
        }
    }

    /// Where the main window goes when setup ends.
    enum Exit: Equatable { case today, aiSettings }

    @Published private(set) var step: Step
    /// Set once setup has ended; the sheet closes.
    @Published private(set) var exit: Exit?
    /// A Calendar request is waiting for the person's answer in the macOS prompt.
    @Published private(set) var isRequestingCalendar = false

    private let actions: OnboardingActions

    init(actions: OnboardingActions, step: Step = .welcome) {
        self.actions = actions
        self.step = step
    }

    var isFirstStep: Bool { step == Step.allCases.first }
    var isLastStep: Bool { step == Step.allCases.last }

    /// "Step 2 of 4", for VoiceOver.
    var position: String { "Step \(step.rawValue + 1) of \(Step.allCases.count)" }

    /// Continue, or Finish on the last page (to Today).
    func advance() {
        guard let next = Step(rawValue: step.rawValue + 1) else {
            finish(.today)
            return
        }
        step = next
    }

    func back() {
        guard let previous = Step(rawValue: step.rawValue - 1) else { return }
        step = previous
    }

    /// Ends setup now and shows Today; the vault and access stay available in Settings.
    func skip() { finish(.today) }

    /// Ends setup and shows Settings › AI, where the Assistant is turned on and its key saved.
    func openAISettings() { finish(.aiSettings) }

    func chooseVault() { actions.chooseVault() }

    func requestCalendarAccess() async {
        guard !isRequestingCalendar else { return }
        isRequestingCalendar = true
        await actions.requestCalendarAccess()
        isRequestingCalendar = false
    }

    func openCalendarPrivacySettings() { actions.openCalendarPrivacySettings() }

    private func finish(_ exit: Exit) {
        guard self.exit == nil else { return }
        self.exit = exit
        actions.complete(exit)
    }
}
