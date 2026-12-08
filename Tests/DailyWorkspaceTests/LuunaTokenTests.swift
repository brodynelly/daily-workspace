import DailyCore
import Foundation
import XCTest

@testable import DailyWorkspace

/// The Luuna token is kept per runtime origin, and an origin becomes the saved one only after its credential
/// operation succeeded, so a refused or missing token can never pair one runtime with another runtime's token.
@MainActor
final class LuunaTokenTests: XCTestCase {
    private var directory: WorkspaceDirectory!
    private var keys: FakeKeyStore!
    private var first: LuunaOrigin!
    private var second: LuunaOrigin!

    override func setUp() async throws {
        directory = WorkspaceDirectory(url: try makeTemporaryVault(self))
        keys = FakeKeyStore()
        first = try LuunaOrigin(validating: "http://localhost:4300")
        second = try LuunaOrigin(validating: "http://localhost:5300")
    }

    /// A launch over the same app folder and Keychain service.
    private func launch() -> AppModel {
        AppModel(dependencies: .test(directory: directory, luunaKeys: keys))
    }

    private func tokens(_ origin: LuunaOrigin) -> FakeKeyStore { keys.fake(LuunaSettings.account(for: origin)) }

    func testSavingWithoutATokenLogsAMissingTokenNoticeWithNoSecret() throws {
        let empty = try LuunaOrigin(validating: "http://127.0.0.1:4917")
        let saved = try LuunaOrigin(validating: "http://127.0.0.1:4918")
        let model = launch()

        XCTAssertNil(model.connectLuuna(origin: empty.description, token: ""))
        XCTAssertNil(model.connectLuuna(origin: saved.description, token: "secret-token-value"))

        let lines = Log.buffer.entries.filter { $0.category == "luuna" }.map(\.message)
        XCTAssertEqual(lines.filter { $0 == "Luuna: no token saved for http://127.0.0.1:4917" }.count, 1)
        XCTAssertFalse(lines.contains { $0.contains("4918") }, "A saved token logs no notice")
        XCTAssertFalse(lines.contains { $0.contains("secret-token-value") })
    }

    func testARefusedSwitchKeepsTheOldOriginAndItsTokenAfterARelaunch() {
        let model = launch()
        XCTAssertNil(model.connectLuuna(origin: first.description, token: "first-token"))

        keys.saveError = TestFailure("Keychain refused")
        tokens(second).saveError = TestFailure("Keychain refused")
        XCTAssertNotNil(model.connectLuuna(origin: second.description, token: "second-token"))
        XCTAssertEqual(model.luuna.origin, first)
        XCTAssertEqual(model.luunaWorkToken, "first-token")

        let relaunched = launch()
        XCTAssertEqual(relaunched.luuna.origin, first)
        XCTAssertEqual(relaunched.luunaWorkToken, "first-token")
        XCTAssertNil(tokens(second).key, "The second runtime never receives the first runtime's token")
    }

    func testKeepingTheTokenForANewOriginNeverLendsItTheOldOne() {
        let model = launch()
        XCTAssertNil(model.connectLuuna(origin: first.description, token: "first-token"))

        XCTAssertNil(model.connectLuuna(origin: second.description, token: nil))
        XCTAssertEqual(model.luuna.origin, second)
        XCTAssertNil(model.luunaWorkToken)
        XCTAssertFalse(model.luuna.hasToken)
        XCTAssertNil(launch().luunaWorkToken)

        XCTAssertNil(model.connectLuuna(origin: first.description, token: nil), "nil keeps the origin's own token")
        XCTAssertEqual(model.luunaWorkToken, "first-token")
    }

    func testTheGlobalTokenMovesOnlyToTheOriginItWasSavedWith() throws {
        try LuunaHostAccessStore(directory: directory).save(LuunaHostAccess(origin: first))
        keys.key = "global-token"  // the single account used before tokens were keyed by origin
        XCTAssertEqual(launch().luunaWorkToken, "global-token")

        let model = launch()
        XCTAssertNil(model.connectLuuna(origin: second.description, token: nil))
        XCTAssertNil(model.luunaWorkToken)
        XCTAssertNil(keys.key, "The global entry is gone once moved")
        XCTAssertEqual(tokens(first).key, "global-token")
        XCTAssertNil(tokens(second).key)
        XCTAssertNil(launch().luunaWorkToken)

        XCTAssertNil(model.connectLuuna(origin: first.description, token: nil))
        XCTAssertEqual(model.luunaWorkToken, "global-token")
    }

    func testACorruptHostFileLeavesTheGlobalTokenUnmatched() async throws {
        try await assertTheGlobalTokenIsUnmatched { try write("{not json", to: self.directory.luunaHostURL) }
    }

    func testAMissingHostFileLeavesTheGlobalTokenUnmatched() async throws {
        try await assertTheGlobalTokenIsUnmatched {}
    }

    func testAnUnreadableHostFileLeavesTheGlobalTokenUnmatched() throws {
        try LuunaHostAccessStore(directory: directory).save(LuunaHostAccess(origin: first))
        keys.key = "global-token"
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: directory.luunaHostURL.path)
        defer {
            try? FileManager.default.setAttributes(
                [.posixPermissions: 0o600], ofItemAtPath: directory.luunaHostURL.path)
        }

        let model = launch()
        XCTAssertEqual(model.luuna.origin, .standard)
        XCTAssertNil(model.luunaWorkToken, "The standard origin is not the saved one")
        XCTAssertNotNil(model.connectLuuna(origin: second.description, token: nil), "The host file cannot be saved")
        XCTAssertEqual(keys.fake(LuunaSettings.unmatchedAccount).key, "global-token")
        XCTAssertNil(keys.key)
        XCTAssertNil(tokens(second).key)
    }

    /// With no runtime URL saved in `luuna-host.json`, the token kept before tokens were keyed by origin is lent to
    /// no origin: not at launch, not by the background read and not after a connect. A successful save clears
    /// the unmatched account only after host persistence succeeds.
    private func assertTheGlobalTokenIsUnmatched(_ prepareHost: () throws -> Void) async throws {
        keys.key = "global-token"
        try prepareHost()
        var dependencies = AppModel.Dependencies.test(directory: directory, luunaKeys: keys)
        dependencies.observesSystem = true
        let background = AppModel(dependencies: dependencies)
        try await waitUntil { !background.luunaCredentialLoading }
        XCTAssertNil(background.luunaWorkToken)
        XCTAssertFalse(background.luuna.hasToken)
        XCTAssertEqual(background.luunaSettingsNotice?.contains(LuunaSettings.unmatchedTokenNotice), true)

        try prepareHost()
        let model = launch()
        XCTAssertEqual(model.luuna.origin, .standard)
        XCTAssertNil(model.luunaWorkToken)
        XCTAssertEqual(model.luunaSettingsNotice?.contains(LuunaSettings.unmatchedTokenNotice), true)

        XCTAssertNil(model.connectLuuna(origin: LuunaOrigin.standard.description, token: nil))
        XCTAssertNil(model.luunaWorkToken)
        XCTAssertNil(model.luunaSettingsNotice)
        XCTAssertNil(model.connectLuuna(origin: second.description, token: nil))
        XCTAssertNil(model.luunaWorkToken)
        XCTAssertNil(launch().luunaWorkToken)
        XCTAssertNil(keys.key, "Moved out of the default account")
        XCTAssertNil(keys.fake(LuunaSettings.unmatchedAccount).key, "Cleared after a successful nil-token save")
        for origin: LuunaOrigin in [.standard, first, second] { XCTAssertNil(tokens(origin).key, "\(origin)") }
    }

    func testSuccessfulSavesClearExistingAndNewlyMigratedUnmatchedCredentials() {
        for legacyInDefault in [false, true] {
            // nil is keep/connect, not a token write; both it and an explicit replacement clean up.
            for replacement: String? in [nil, "fixture-new"] {
                keys.key = legacyInDefault ? "fixture-legacy" : nil
                keys.fake(LuunaSettings.unmatchedAccount).key = legacyInDefault ? nil : "fixture-legacy"
                tokens(first).key = "fixture-first"
                tokens(second).key = "fixture-second"
                // No saved host proves ownership of the legacy default account.
                try? FileManager.default.removeItem(at: directory.luunaHostURL)
                let model = launch()

                XCTAssertNil(model.connectLuuna(origin: first.description, token: replacement))
                XCTAssertEqual(tokens(first).key, replacement ?? "fixture-first")
                XCTAssertEqual(tokens(second).key, "fixture-second")
                XCTAssertNil(keys.key)
                XCTAssertNil(keys.fake(LuunaSettings.unmatchedAccount).key)
                XCTAssertEqual(launch().luunaWorkToken, replacement ?? "fixture-first")
            }
        }
    }

    func testRemoveClearsSelectedAndUnmatchedButNotOtherOrigins() {
        for legacyInDefault in [false, true] {
            try? FileManager.default.removeItem(at: directory.luunaHostURL)
            keys.key = legacyInDefault ? "fixture-legacy" : nil
            keys.fake(LuunaSettings.unmatchedAccount).key = legacyInDefault ? nil : "fixture-legacy"
            tokens(first).key = "fixture-first"
            tokens(second).key = "fixture-second"
            let model = launch()

            XCTAssertNil(model.connectLuuna(origin: first.description, token: ""))
            XCTAssertNil(tokens(first).key)
            XCTAssertNil(keys.key)
            XCTAssertNil(keys.fake(LuunaSettings.unmatchedAccount).key)
            XCTAssertEqual(tokens(second).key, "fixture-second")
            XCTAssertNil(launch().luunaWorkToken)
        }
    }

    func testRemoveCanClearOnlyAnUnmatchedCredential() {
        keys.fake(LuunaSettings.unmatchedAccount).key = "fixture-legacy"
        let model = launch()
        XCTAssertFalse(model.luuna.hasToken)

        XCTAssertNil(model.connectLuuna(origin: model.luuna.origin.description, token: ""))
        XCTAssertNil(keys.fake(LuunaSettings.unmatchedAccount).key)
        XCTAssertNil(launch().luunaWorkToken)
    }

    func testQuarantinedCredentialIsNeverUsedByLaunchOrBackgroundLoading() async throws {
        keys.fake(LuunaSettings.unmatchedAccount).key = "fixture-legacy"
        for origin: LuunaOrigin in [.standard, first, second] {
            try LuunaHostAccessStore(directory: directory).save(LuunaHostAccess(origin: origin))
            XCTAssertNil(launch().luunaWorkToken)
            var dependencies = AppModel.Dependencies.test(directory: directory, luunaKeys: keys)
            dependencies.observesSystem = true
            let model = AppModel(dependencies: dependencies)
            try await waitUntil { !model.luunaCredentialLoading }
            XCTAssertNil(model.luunaWorkToken)
            XCTAssertFalse(model.luuna.hasToken)
            XCTAssertEqual(keys.fake(LuunaSettings.unmatchedAccount).key, "fixture-legacy")
        }
    }

    func testFailedTokenSavePreservesExistingOrNewlyMigratedQuarantine() {
        for legacyInDefault in [false, true] {
            keys.key = legacyInDefault ? "fixture-legacy" : nil
            keys.fake(LuunaSettings.unmatchedAccount).key = legacyInDefault ? nil : "fixture-legacy"
            tokens(first).saveError = TestFailure("Refused")
            let model = launch()

            XCTAssertNotNil(model.connectLuuna(origin: first.description, token: "fixture-new"))
            XCTAssertEqual(model.luuna.origin, .standard)
            XCTAssertNil(model.luunaWorkToken)
            XCTAssertEqual(keys.fake(LuunaSettings.unmatchedAccount).key, "fixture-legacy")
        }
    }

    func testRefusedSelectedTokenRemovalPreservesQuarantineAndOtherOrigins() {
        tokens(first).key = "fixture-first"
        tokens(second).key = "fixture-second"
        keys.fake(LuunaSettings.unmatchedAccount).key = "fixture-legacy"
        tokens(first).saveError = TestFailure("Refused")
        let model = launch()

        XCTAssertNotNil(model.connectLuuna(origin: first.description, token: ""))
        XCTAssertEqual(tokens(first).key, "fixture-first")
        XCTAssertEqual(tokens(second).key, "fixture-second")
        XCTAssertEqual(keys.fake(LuunaSettings.unmatchedAccount).key, "fixture-legacy")
        XCTAssertEqual(model.luuna.origin, .standard)
    }

    func testInvalidOriginDoesNotMigrateOrCleanUpCredentials() {
        keys.key = "fixture-legacy"
        keys.fake(LuunaSettings.unmatchedAccount).key = "fixture-unmatched"
        let model = launch()

        XCTAssertNotNil(model.connectLuuna(origin: "https://localhost:4300", token: ""))
        XCTAssertEqual(keys.key, "fixture-legacy")
        XCTAssertEqual(keys.fake(LuunaSettings.unmatchedAccount).key, "fixture-unmatched")
    }

    func testCleanupRefusalIsReportedAndDoesNotReconnect() {
        let unmatched = keys.fake(LuunaSettings.unmatchedAccount)
        for replacement: String? in [nil, "fixture-new", ""] {
            unmatched.key = "fixture-legacy"
            unmatched.saveError = TestFailure("Refused")
            tokens(first).key = "fixture-first"
            tokens(second).key = "fixture-second"
            let model = launch()
            let previousOrigin = model.luuna.origin
            let previousToken = model.luunaWorkToken

            XCTAssertEqual(
                model.connectLuuna(origin: first.description, token: replacement),
                "The unmatched Luuna token could not be removed from the Keychain. Try again.")
            XCTAssertEqual(model.luuna.origin, previousOrigin)
            XCTAssertEqual(model.luunaWorkToken, previousToken)
            XCTAssertEqual(unmatched.key, "fixture-legacy")
            XCTAssertEqual(tokens(second).key, "fixture-second")
            // Persistence has already succeeded; report partial completion, not a rollback.
            XCTAssertEqual(tokens(first).key, replacement == "" ? nil : replacement ?? "fixture-first")
            unmatched.saveError = nil
            XCTAssertNil(model.connectLuuna(origin: first.description, token: replacement))
            XCTAssertNil(unmatched.key)
        }
    }

    func testLegacyMigrationDoesNotOverwriteANewerProvenOriginToken() throws {
        try LuunaHostAccessStore(directory: directory).save(LuunaHostAccess(origin: first))
        keys.key = "fixture-legacy"
        tokens(first).key = "fixture-newer"
        keys.fake(LuunaSettings.unmatchedAccount).key = "fixture-unmatched"
        let model = launch()

        XCTAssertNil(model.connectLuuna(origin: second.description, token: nil))
        XCTAssertEqual(tokens(first).key, "fixture-newer")
        XCTAssertNil(model.luunaWorkToken)
        XCTAssertNil(keys.key)
        XCTAssertNil(keys.fake(LuunaSettings.unmatchedAccount).key)
    }

    private func waitUntil(_ condition: @MainActor () -> Bool) async throws {
        for _ in 0..<200 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("The background credential read did not finish within two seconds")
    }
}
