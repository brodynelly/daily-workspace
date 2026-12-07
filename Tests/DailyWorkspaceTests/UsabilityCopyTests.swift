import DailyCore
import XCTest

@testable import DailyWorkspace

/// Words a newcomer relies on: where questions go with each engine, what a missing `lu` means, why a disabled
/// control is disabled, and the routine time picker's round trip. Presentation only.
@MainActor
final class UsabilityCopyTests: XCTestCase {
    func testTheLuunaEngineDisclosureNamesLuunaAndTheSelectedProvider() {
        let openRouter = AssistantConnect.disclosure(engine: .luuna, provider: .openRouter)
        XCTAssertTrue(openRouter.contains("Luuna's agent host"))
        XCTAssertTrue(openRouter.contains("OpenRouter"))
        XCTAssertFalse(openRouter.contains("Anthropic"))
        XCTAssertTrue(AssistantConnect.disclosure(engine: .luuna, provider: .anthropic).contains("Anthropic"))
        XCTAssertFalse(AssistantConnect.disclosure(engine: .local, provider: .openRouter).contains("Luuna"))
    }

    func testTheComposerSaysQuestionsGoThroughLuunaOnlyWithTheLuunaEngine() {
        XCTAssertEqual(
            AssistantComposer.disclosure(for: .openRouter, engine: .luuna),
            "Questions and the sources read to answer them are sent to Luuna's agent host, then to OpenRouter and "
                + "its selected model provider.")
        XCTAssertEqual(
            AssistantComposer.shortDisclosure(for: .anthropic, engine: .luuna), "Sent to Anthropic through Luuna")
        XCTAssertEqual(AssistantComposer.shortDisclosure(for: .anthropic), "Sent to Anthropic")
    }

    func testAMissingLuCommandSaysWhatToInstall() {
        let luuna = LuunaStore(reader: FakeLuunaReader(), token: "tok")
        let missing = LuunaStatusWords.connection(luuna, cliInstalled: false)
        XCTAssertEqual(missing.tone, .attention)
        XCTAssertTrue(missing.text.contains("~/.local/bin/lu"))
        XCTAssertFalse(LuunaStatusWords.connection(luuna, cliInstalled: true).text.contains("~/.local/bin/lu"))
    }

    func testCheckNowSaysWhatWouldEnableIt() {
        let preferences = Preferences(store: InMemorySettings())
        preferences.assistantEnabled = false
        XCTAssertEqual(
            TodaySentinelSection.checkNowBlocker(preferences), "Turn on the Assistant in Settings → AI to check now")
        preferences.assistantEnabled = true
        preferences.sentinel.enabled = false
        XCTAssertEqual(
            TodaySentinelSection.checkNowBlocker(preferences),
            "Turn on the Sentinel in Settings → AI → Sentinel to check now")
        preferences.sentinel.enabled = true
        XCTAssertNil(TodaySentinelSection.checkNowBlocker(preferences))
    }

    func testTheRoutineTimePickerKeepsTheHourAndMinute() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Chicago")!
        let day = Date(timeIntervalSince1970: 1_800_000_000)
        let date = AgentRoutinesSettings.date(hour: 7, minute: 45, calendar: calendar, on: day)
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        XCTAssertEqual(parts.hour, 7)
        XCTAssertEqual(parts.minute, 45)
    }
}

/// Settings → AI split into pages, plain names for lookups and efforts, editable Sentinel times and the token
/// commands the app shows but never runs.
@MainActor
final class AISettingsPagesTests: XCTestCase {
    func testAIPagesAreAssistantAgentSentinelAdvancedEachWithHelp() {
        XCTAssertEqual(AISettingsPage.allCases.map(\.title), ["Assistant", "Agent", "Sentinel", "Advanced"])
        XCTAssertTrue(AISettingsPage.allCases.allSatisfy { !$0.help.isEmpty })
    }

    func testLookupsAndEffortsHavePlainNames() {
        XCTAssertEqual(AIRuntimeSettingsSection.toolTitle(.getAgenda), "Get agenda")
        XCTAssertEqual(AIRuntimeSettingsSection.toolTitle(.listOpenLoops), "List open loops")
        XCTAssertEqual(AIRuntimeSettingsSection.effortTitle("xhigh"), "Extra high")
        XCTAssertEqual(AIRuntimeSettingsSection.effortTitle("medium"), "Medium")
    }

    func testSentinelTimesRoundTripThroughThePicker() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Chicago")!
        let day = Date(timeIntervalSince1970: 1_800_000_000)
        for minutes in [0, 8 * 60, 16 * 60 + 30, 23 * 60 + 59] {
            let date = AISentinelSettingsSection.date(minutes: minutes, calendar: calendar, on: day)
            XCTAssertEqual(AISentinelSettingsSection.minutes(of: date, calendar: calendar), minutes)
        }
    }

    func testEditingADigestPastAnotherKeepsEachPickersSlot() {
        // 08:00 moved to 18:00 stays in the first slot, so a later minute edit changes that digest, not 16:00.
        let moved = AISentinelSettingsSection.editedDigests([480, 960], at: 0, to: 1_080)
        XCTAssertEqual(moved, [1_080, 960])
        XCTAssertEqual(AISentinelSettingsSection.editedDigests([1_080, 960], at: 0, to: 1_110), [1_110, 960])
        XCTAssertNil(AISentinelSettingsSection.editedDigests([480, 960], at: 0, to: 960))
        XCTAssertNil(AISentinelSettingsSection.editedDigests([480, 960], at: 2, to: 600))
    }

    func testTokenRowsShowTheCommandThatMintsEachToken() {
        XCTAssertEqual(
            LuunaAgentTokenRow.mintCommand(sentinel: false), "~/.local/bin/lu agent token daily-workspace --json")
        XCTAssertEqual(
            LuunaAgentTokenRow.mintCommand(sentinel: true),
            "~/.local/bin/lu agent token daily-workspace-sentinel --json")
    }
}
