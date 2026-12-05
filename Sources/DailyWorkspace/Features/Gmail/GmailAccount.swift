import AppKit
import Combine
import DailyCore
import Foundation

/// One connected Gmail account: the person's own Google OAuth client (from Settings), the sign-in, and the reads
/// and label changes the Mail screen makes. The client id, client secret and refresh token live only in the
/// Keychain; access tokens only in memory. Nothing here sends mail: Open and Reply open Gmail on the web.
@MainActor
final class GmailAccount: ObservableObject {
    enum State: Equatable {
        /// No OAuth client is saved yet.
        case needsClient
        /// A client is saved; no account is signed in.
        case signedOut
        /// Waiting for the browser.
        case signingIn
        case connected
        case failed(String)
    }

    static let keyService = "daily-workspace.gmail"

    @Published private(set) var state: State = .needsClient
    /// Called after sign-in or sign-out so the Mail list reads Gmail again.
    var onChange: (@MainActor () -> Void)?

    private let store: AccountKeyStore
    private let makeSession: @Sendable () -> URLSession
    private var tokens: GmailOAuth.Tokens?
    private var loopback: GmailLoopback?
    /// Counts sign-in attempts; Cancel sign-in moves it on so a late answer is ignored.
    private var signInAttempt = 0
    /// Moves on whenever the account or client changes, so a token or address fetched for the old one is dropped.
    private var accountGeneration = 0
    private var address: String?
    /// True while a disconnect could not remove the token: reads and actions treat Gmail as not connected.
    private(set) var disconnecting = false

    init(
        store: AccountKeyStore = KeychainAPIKeyStore(service: keyService),
        makeSession: @escaping @Sendable () -> URLSession = {
            MessagesAPIClient.ephemeralSession(idleTimeout: 30, totalTimeout: 60)
        }
    ) {
        self.store = store
        self.makeSession = makeSession
    }

    // MARK: Client and sign-in

    /// Reads what the Keychain holds, to show the right state in Settings.
    func reload() {
        // A disconnect the Keychain refused keeps saying so until it finishes.
        guard state != .signingIn, !disconnecting else { return }
        if (try? clientID())?.isEmpty ?? true {
            state = .needsClient
        } else {
            state = ((try? refreshToken())?.isEmpty ?? true) ? .signedOut : .connected
        }
    }

    /// Saves the person's OAuth client (a Google Cloud "Desktop app" client). An empty id removes it.
    func saveClient(id: String, secret: String) {
        let id = id.trimmingCharacters(in: .whitespacesAndNewlines)
        let secret = secret.trimmingCharacters(in: .whitespacesAndNewlines)
        let changed = id != savedClientID || secret != ((try? store.account("client-secret").read()) ?? "")
        do {
            // A token belongs to the client that issued it: a new client needs a new sign-in.
            if changed {
                // A sign-in still waiting on Google belongs to the old client: end it so it saves nothing.
                if state == .signingIn { cancelSignIn() }
                try store.account("refresh-token").save("")
                forgetAccount()
            }
            try store.account("client-id").save(id)
            try store.account("client-secret").save(secret)
            reload()
            if changed { onChange?() }
        } catch {
            state = .failed("The Keychain did not save the client: \(error.localizedDescription)")
        }
    }

    var savedClientID: String { (try? clientID()) ?? "" }

    /// Opens Google's sign-in in the browser and waits for its answer on a loopback port.
    func connect() async {
        guard let id = try? clientID(), !id.isEmpty, let secret = try? store.account("client-secret").read() else {
            state = .needsClient
            return
        }
        state = .signingIn
        signInAttempt += 1
        let attempt = signInAttempt
        do {
            let loopback = try GmailLoopback()
            self.loopback = loopback
            defer {
                loopback.stop()
                // A newer sign-in may have its own listener by now: clear only this attempt's.
                if self.loopback === loopback { self.loopback = nil }
            }
            let redirect = try await loopback.start()
            let verifier = GmailOAuth.makeVerifier()
            let expected = GmailOAuth.makeVerifier()
            guard
                let url = GmailOAuth.authorizationURL(
                    clientID: id, redirect: redirect, challenge: GmailOAuth.challenge(for: verifier), state: expected)
            else { throw GmailOAuth.Failure.noCode }
            NSWorkspace.shared.open(url)
            let code = try GmailOAuth.code(fromRequest: try await loopback.request(), state: expected).get()
            let session = makeSession()
            defer { session.invalidateAndCancel() }
            let tokens = try await GmailOAuth.exchange(
                code: code, verifier: verifier, redirect: redirect, client: .init(id: id, secret: secret),
                session: session)
            // Cancel sign-in during the exchange makes this attempt stale: save nothing from it.
            guard attempt == signInAttempt else { return }
            guard let refresh = tokens.refresh else { throw GmailOAuth.Failure.token("no refresh token") }
            try store.account("refresh-token").save(refresh)
            disconnecting = false
            forgetAccount()
            self.tokens = tokens
            state = .connected
            NSApp.activate()
            onChange?()
        } catch is CancellationError {
            // Cancel sign-in already put the account back as it was.
        } catch {
            // An attempt that was cancelled or overtaken reports nothing over the newer state.
            guard attempt == signInAttempt else { return }
            state = .failed(error.localizedDescription)
        }
    }

    func cancelSignIn() {
        signInAttempt += 1
        loopback?.stop()
        loopback = nil
        state = .signedOut
        reload()
    }

    /// Forgets the account here (the Keychain token) and asks Google to revoke it.
    func disconnect() {
        let refresh = try? refreshToken()
        // Until the Keychain lets go of the token, nothing here uses it, even if it is still stored.
        disconnecting = true
        forgetAccount()
        do {
            try store.account("refresh-token").save("")
            disconnecting = false
            reload()
        } catch {
            state = .failed("Disconnect did not finish: the Keychain kept the sign-in. Try Disconnect again.")
        }
        onChange?()
        guard let refresh, !refresh.isEmpty, let revoke = URL(string: "https://oauth2.googleapis.com/revoke") else {
            return
        }
        let session = makeSession()
        Task.detached {
            var request = URLRequest(url: revoke)
            request.httpMethod = "POST"
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            request.httpBody = GmailOAuth.formBody([("token", refresh)])
            _ = try? await session.data(for: request)
            session.invalidateAndCancel()
        }
    }

    // MARK: Reading

    /// The listed messages as open loops. Not connected reads as unauthorized, never as an empty inbox.
    func readLoops() async -> SourceObservation<[OpenLoop]> {
        let now = Date()
        guard let refresh = try? refreshToken(), !refresh.isEmpty else {
            return SourceObservation(state: .unauthorized, value: [], observedAt: now)
        }
        let session = makeSession()
        defer { session.invalidateAndCancel() }
        do {
            let client = GmailClient(token: try await accessToken(refresh: refresh, session: session), session: session)
            let listed = try await client.listIDs()
            var loops: [OpenLoop] = []
            var failed = 0
            for id in listed.ids {
                guard let message = try? await client.message(id) else {
                    failed += 1
                    continue
                }
                if let loop = GmailOpenLoopReader.loop(message, observedAt: now) { loops.append(loop) }
            }
            var issues: [SourceIssue] = []
            if listed.more { issues.append(GmailOpenLoopReader.cappedIssue) }
            if failed > 0 { issues.append(SourceIssue(message: "\(failed) Gmail messages could not be read.")) }
            return SourceObservation(
                state: .readable(count: loops.count, issues: issues), value: loops, observedAt: now,
                lastSuccessAt: now)
        } catch GmailClient.Failure.unauthorized {
            tokens = nil
            return SourceObservation(
                state: .unavailable(reason: "Google refused the saved sign-in. Connect Gmail again in Settings."),
                value: [], observedAt: now)
        } catch {
            return SourceObservation(
                state: .unavailable(reason: "Gmail could not be read."), value: [], observedAt: now)
        }
    }

    // MARK: Actions

    /// Runs one action on a Gmail message. Nil once Gmail confirmed it, or the reason it did not happen.
    func perform(_ action: MailMessageAction, messageID: String) async -> String? {
        guard let change = GmailOpenLoopReader.labelChange(action) else {
            guard let account = await emailAddress(),
                let url = GmailOpenLoopReader.webURL(messageID: messageID, account: account),
                NSWorkspace.shared.open(url)
            else { return "Gmail could not be opened." }
            return nil
        }
        guard let refresh = try? refreshToken(), !refresh.isEmpty else { return "Gmail is not connected." }
        let session = makeSession()
        defer { session.invalidateAndCancel() }
        do {
            let client = GmailClient(token: try await accessToken(refresh: refresh, session: session), session: session)
            try await client.modify(messageID, add: change.add, remove: change.remove)
            return nil
        } catch {
            return "Gmail did not make the change."
        }
    }

    // MARK: Tokens

    private func accessToken(refresh: String, session: URLSession) async throws -> String {
        if let tokens, tokens.expires > Date() { return tokens.access }
        guard let id = try clientID(), let secret = try store.account("client-secret").read() else {
            throw GmailClient.Failure.unauthorized
        }
        let generation = accountGeneration
        let fresh = try await GmailOAuth.refresh(token: refresh, clientID: id, secret: secret, session: session)
        // A disconnect, new client or new sign-in while Google answered: this token is for an account that is gone.
        guard generation == accountGeneration else { throw GmailClient.Failure.unauthorized }
        tokens = fresh
        return fresh.access
    }

    /// The connected account's address, read once per account.
    private func emailAddress() async -> String? {
        if let address { return address }
        guard let refresh = try? refreshToken(), !refresh.isEmpty else { return nil }
        let generation = accountGeneration
        let session = makeSession()
        defer { session.invalidateAndCancel() }
        guard
            let found = try? await GmailClient(
                token: try await accessToken(refresh: refresh, session: session), session: session
            ).emailAddress(),
            generation == accountGeneration
        else { return nil }
        address = found
        return found
    }

    /// Forgets the cached token and address and makes any request in flight stale.
    private func forgetAccount() {
        accountGeneration += 1
        tokens = nil
        address = nil
    }

    private func clientID() throws -> String? { try store.account("client-id").read() }
    private func refreshToken() throws -> String? {
        disconnecting ? nil : try store.account("refresh-token").read()
    }
}
