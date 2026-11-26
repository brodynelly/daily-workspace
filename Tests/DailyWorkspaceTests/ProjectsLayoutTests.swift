import DailyCore
import XCTest

@testable import DailyWorkspace

/// The Projects screen's presentation rules: when the project list folds away, how the goal collapses, the
/// list's read-state words and the tones beside native Luuna values.
@MainActor
final class ProjectsLayoutTests: XCTestCase {
    func testListShowsBesideTheDetailWhenBothFit() {
        // 1440 and 1100 windows with the 210 pt sidebar leave 1230 and 890 pt.
        for width: CGFloat in [1230, 890, 681] {
            let layout = ProjectsLayout(width: width, hasSelection: true, listRequested: false)
            XCTAssertTrue(layout.listFits, "\(width)")
            XCTAssertTrue(layout.showsList, "\(width)")
            XCTAssertFalse(layout.offersListToggle, "No toggle while both fit (\(width))")
        }
        XCTAssertTrue(ProjectsLayout(width: 0, hasSelection: true, listRequested: false).showsList, "Before layout")
    }

    func testListFoldsAwayAtNarrowWidthsOnlyWhileAProjectIsShown() {
        // 860 and 760 windows with the sidebar leave 650 and 550 pt.
        for width: CGFloat in [650, 550] {
            let shown = ProjectsLayout(width: width, hasSelection: true, listRequested: false)
            XCTAssertFalse(shown.showsList, "The detail keeps the width (\(width))")
            XCTAssertTrue(shown.offersListToggle)

            let requested = ProjectsLayout(width: width, hasSelection: true, listRequested: true)
            XCTAssertTrue(requested.showsList, "The toolbar toggle brings the list back")

            let browsing = ProjectsLayout(width: width, hasSelection: false, listRequested: false)
            XCTAssertTrue(browsing.showsList, "With nothing selected the list is what there is to see")
            XCTAssertFalse(browsing.offersListToggle)
        }
    }

    func testGoalCollapsesToItsFirstParagraphAndKnowsWhenTheReaderCutIt() {
        XCTAssertEqual(ProjectGoalText.collapsed("First.\n\nSecond."), "First.")
        XCTAssertEqual(ProjectGoalText.collapsed("Only one."), "Only one.")
        XCTAssertTrue(ProjectGoalText.wasCut("Keeps going until the bound…"))
        XCTAssertFalse(ProjectGoalText.wasCut("A whole sentence."))
    }

    func testListFootCountsProjectsNotHubs() {
        let five = SourceObservation(
            state: .populated, value: Array(repeating: Self.hub, count: 5), observedAt: Date())
        XCTAssertEqual(ProjectList.status(of: five).text, "01-projects: 5 projects")
        let one = SourceObservation(state: .populated, value: [Self.hub], observedAt: Date())
        XCTAssertEqual(ProjectList.status(of: one).text, "01-projects: 1 project")

        let missing = SourceObservation<[ProjectHub]>(
            state: .unavailable(reason: "01-projects was not found"), value: [], observedAt: Date())
        let status = ProjectList.status(of: missing)
        XCTAssertNotEqual(status.tone, .neutral, "An unreadable folder is never shown as nothing to do")
        XCTAssertTrue(status.text.contains("unavailable"), status.text)
    }

    func testNativeValuesKeepTheirTextAndAreNeverGreen() {
        let values = [
            "running", "in_progress", "open", "done", "completed", "closed", "merged", "succeeded", "passed",
            "verified", "blocked", "failed", "cancelled", "paused", "needs_review", "something-new",
        ]
        for value in values {
            XCTAssertNotEqual(
                LuunaStatusWords.tone(forNative: LuunaNativeValue(rawValue: value)), .success,
                "\(value) is native workflow text, not verified evidence")
        }
        XCTAssertEqual(LuunaStatusWords.tone(forNative: "running"), .active)
        XCTAssertEqual(LuunaStatusWords.tone(forNative: "in_progress"), .active)
        XCTAssertEqual(LuunaStatusWords.tone(forNative: "failed"), .danger)
        XCTAssertEqual(LuunaStatusWords.tone(forNative: "cancelled"), .interrupted)
        XCTAssertEqual(LuunaStatusWords.tone(forNative: "completed"), .neutral)
        XCTAssertEqual(LuunaStatusWords.tone(forNative: "open"), .neutral)
        XCTAssertEqual(LuunaStatusWords.tone(forNative: nil), .neutral)
    }

    private static let hub = ProjectHubParser.hub(
        text: "---\ntype: project\n---\n# Alpha\n\nThe alpha project.\n", path: "01-projects/alpha/alpha.md")
}
