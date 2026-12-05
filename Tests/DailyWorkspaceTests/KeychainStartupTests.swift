import AppKit
import DailyCore
import Foundation
import SwiftUI
import XCTest

@testable import DailyWorkspace

/// A Keychain service whose first read stalls until `release` is signalled, as the security daemon can at launch;
/// later reads answer at once. Its own account starts with `token`, and `account(_:)` shares the same storage.
private final class BlockingCredential: AccountKeyStore, @unchecked Sendable {
    private final class Service: @unchecked Sendable {
        let lock = NSLock()
        var keys: [String: String] = [:]
        var reads = 0
    }

    let started: XCTestExpectation
    let release: DispatchSemaphore
    private let service: Service
    private let name: String
    var readCount: Int { service.lock.withLock { service.reads } }

    /// `token` starts in `account`, by default this store's own account.
    init(started: XCTestExpectation, token: String = "stale-token", account: String = "api-key") {
        self.started = started
        release = DispatchSemaphore(value: 0)
        service = Service()
        name = "api-key"
        service.keys[account] = token
    }

    private init(_ parent: BlockingCredential, name: String) {
        started = parent.started
        release = parent.release
        service = parent.service
        self.name = name
    }

    /// The value saved under `account`.
    func saved(_ account: String) -> String? { service.lock.withLock { service.keys[account] } }

    func account(_ name: String) -> APIKeyStore { BlockingCredential(self, name: name) }

    func read() throws -> String? {
        let first = service.lock.withLock {
            service.reads += 1
            return service.reads == 1
        }
        if first {
            started.fulfill()
            release.wait()
        }
        return saved(name)
    }

    func save(_ key: String) throws {
        service.lock.withLock { service.keys[name] = key.isEmpty ? nil : key }
    }
}

@MainActor
final class KeychainStartupTests: XCTestCase {
    func testColdStartDoesNotWaitForLuunaKeychainAndPreservesSourceState() async throws {
        let credential = BlockingCredential(
            started: expectation(description: "background Keychain read"),
            account: LuunaSettings.account(for: .standard))
        let directory = WorkspaceDirectory(url: try makeTemporaryVault(self))
        var dependencies = AppModel.Dependencies.test(directory: directory)
        dependencies.observesSystem = true
        dependencies.luunaKeyStore = credential
        let model = AppModel(dependencies: dependencies)
        defer { credential.release.signal() }

        await fulfillment(of: [credential.started], timeout: 2)
        XCTAssertTrue(model.luunaCredentialLoading)
        XCTAssertFalse(model.luuna.hasToken)
        XCTAssertEqual(model.luuna.health.state, .unavailable(.notChecked))

        credential.release.signal()
        try await waitUntil { !model.luunaCredentialLoading }
        XCTAssertEqual(model.luunaWorkToken, "stale-token")
        XCTAssertTrue(model.luuna.hasToken)
    }

    func testInteractiveConnectionCannotBeOverwrittenByDelayedStartupRead() async throws {
        let credential = BlockingCredential(
            started: expectation(description: "background Keychain read"),
            account: LuunaSettings.account(for: .standard))
        let directory = WorkspaceDirectory(url: try makeTemporaryVault(self))
        var dependencies = AppModel.Dependencies.test(directory: directory)
        dependencies.observesSystem = true
        dependencies.luunaKeyStore = credential
        let model = AppModel(dependencies: dependencies)
        defer { credential.release.signal() }

        await fulfillment(of: [credential.started], timeout: 2)
        XCTAssertNil(model.connectLuuna(origin: LuunaOrigin.standard.description, token: "current-token"))
        XCTAssertEqual(credential.saved(LuunaSettings.account(for: .standard)), "current-token")
        XCTAssertFalse(model.luunaCredentialLoading)
        credential.release.signal()
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(model.luunaWorkToken, "current-token")
        XCTAssertTrue(model.luuna.hasToken)
    }

    func testAssistantCredentialReadStartsOnlyWhenShown() async {
        let credential = BlockingCredential(started: expectation(description: "explicit Assistant key read"))
        let key = AssistantKey(
            store: credential, backgroundReads: true, deferInitialRead: true, openRouterStore: credential)
        defer { credential.release.signal() }
        key.setProvider(.openRouter)
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(credential.readCount, 0)
        XCTAssertTrue(key.isChecking)

        key.refresh()
        await fulfillment(of: [credential.started], timeout: 2)
        XCTAssertEqual(credential.readCount, 1)
        credential.release.signal()
        do {
            try await waitUntil { !key.isChecking }
        } catch { XCTFail("Explicit Assistant key check did not finish") }
        XCTAssertTrue(key.isSaved)
    }

    func testAssistantKeyShowsCheckingInsteadOfNotSetDuringBlockedRead() async {
        let credential = BlockingCredential(started: expectation(description: "background Assistant key read"))
        let key = AssistantKey(store: credential, backgroundReads: true)
        defer { credential.release.signal() }
        await fulfillment(of: [credential.started], timeout: 2)
        XCTAssertTrue(key.isChecking)
        XCTAssertFalse(key.isSaved)
        XCTAssertNil(key.readError)
        credential.release.signal()
        do {
            try await waitUntil { !key.isChecking }
        } catch { XCTFail("Assistant key remained in the checking state") }
        XCTAssertTrue(key.isSaved)
    }

    func testRestartPanelLoadsDeferredKeyForDrafting() async throws {
        let credential = BlockingCredential(started: expectation(description: "restart panel Assistant key read"))
        let key = AssistantKey(
            store: credential, backgroundReads: true, deferInitialRead: true, openRouterStore: FakeKeyStore())
        defer { credential.release.signal() }
        let preferences = Preferences(store: InMemorySettings())
        preferences.assistantEnabled = true
        let restarts = RestartRecords(
            ledger: RestartLedger(
                url: FileManager.default.temporaryDirectory.appendingPathComponent("restart-\(UUID().uuidString)")),
            vaultRoot: { nil })
        let assistant = AssistantSession(
            transport: FakeAgentTransport(), keyStore: credential, context: FakeAssistantContext(),
            openRouterKeyStore: FakeKeyStore())
        let host = NSHostingView(
            rootView: RestartPanelContent(
                slug: "alpha", restarts: restarts, assistant: assistant, preferences: preferences, key: key))
        let window = NSWindow(
            contentRect: NSRect(x: -10_000, y: -10_000, width: 900, height: 600),
            styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = host
        window.orderFront(nil)
        defer { window.orderOut(nil) }

        await fulfillment(of: [credential.started], timeout: 2)
        XCTAssertFalse(key.isSaved)
        credential.release.signal()
        try await waitUntil { key.isSaved }
    }

    private func waitUntil(_ condition: @MainActor () -> Bool) async throws {
        for _ in 0..<200 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("Credential read did not return within two seconds")
    }
}
