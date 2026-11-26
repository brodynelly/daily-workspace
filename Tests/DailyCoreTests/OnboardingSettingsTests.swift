import XCTest

@testable import DailyCore

/// `onboardingCompleted` in `settings.json`: files written before setup existed have no key, and a hand-edited
/// value of the wrong type must not make the rest of the file unreadable.
final class OnboardingSettingsTests: XCTestCase {
    private func decode(_ json: String) throws -> WorkspaceSettings {
        try JSONDecoder().decode(WorkspaceSettings.self, from: Data(json.utf8))
    }

    func testMissingKeyDecodesAsNotCompleted() throws {
        let settings = try decode(#"{"dailyFolder": "250-daily", "vaultPath": "/Users/me/vault"}"#)

        XCTAssertFalse(settings.onboardingCompleted)
        XCTAssertEqual(settings.dailyFolder, "250-daily")
        XCTAssertFalse(WorkspaceSettings().onboardingCompleted)
    }

    func testTrueAndFalseDecode() throws {
        XCTAssertTrue(try decode(#"{"onboardingCompleted": true}"#).onboardingCompleted)
        XCTAssertFalse(try decode(#"{"onboardingCompleted": false}"#).onboardingCompleted)
    }

    func testMalformedValueDecodesAsNotCompletedAndKeepsOtherSettings() throws {
        for value in [#""true""#, "1", #"{"done": true}"#, "null"] {
            let settings = try decode(#"{"dailyFolder": "250-daily", "onboardingCompleted": \#(value)}"#)
            XCTAssertFalse(settings.onboardingCompleted, value)
            XCTAssertEqual(settings.dailyFolder, "250-daily", value)
        }
    }

    func testCompletedIsSavedAndReloaded() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("settings-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let persistence = SettingsPersistence(url: folder.appendingPathComponent("settings.json"))

        try persistence.save(WorkspaceSettings(dailyFolder: "250-daily", onboardingCompleted: true))

        let saved = try String(contentsOf: persistence.url, encoding: .utf8)
        XCTAssertTrue(saved.contains(#""onboardingCompleted" : true"#), saved)
        XCTAssertEqual(try persistence.load()?.onboardingCompleted, true)
    }
}
