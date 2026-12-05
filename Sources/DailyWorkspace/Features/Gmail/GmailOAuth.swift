import CryptoKit
import Foundation
import Network
import Security

/// Google sign-in for Gmail the way Google asks desktop apps to do it: the person's own browser, a one-shot
/// loopback redirect on 127.0.0.1 and PKCE. The app never sees the Google password. The refresh token is kept only
/// in the Keychain (`GmailAccount`); access tokens live in memory.
enum GmailOAuth {
    /// Read, label, archive and mark messages. Gmail's narrower scopes cannot archive or mark read; nothing in the
    /// app sends mail.
    static let scope = "https://www.googleapis.com/auth/gmail.modify"
    static let authorizationEndpoint = "https://accounts.google.com/o/oauth2/v2/auth"
    static let tokenEndpoint = "https://oauth2.googleapis.com/token"

    struct Tokens: Equatable, Sendable {
        let access: String
        let refresh: String?
        let expires: Date
    }

    enum Failure: LocalizedError, Equatable {
        case denied(String)
        case stateMismatch
        case noCode
        case token(String)
        case listener

        var errorDescription: String? {
            switch self {
            case .denied(let reason): return "Google sign-in was not completed (\(reason))."
            case .stateMismatch: return "The sign-in reply did not match this request, so it was ignored."
            case .noCode: return "Google did not return a sign-in code."
            case .token(let reason): return "Google did not issue a token (\(reason))."
            case .listener: return "The app could not listen for Google's reply on this Mac."
            }
        }
    }

    // MARK: PKCE

    /// A fresh PKCE verifier: 32 random bytes, base64url.
    static func makeVerifier() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return base64URL(Data(bytes))
    }

    /// The S256 challenge for a verifier.
    static func challenge(for verifier: String) -> String {
        base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
    }

    static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    // MARK: Requests

    static func authorizationURL(clientID: String, redirect: String, challenge: String, state: String) -> URL? {
        var components = URLComponents(string: authorizationEndpoint)
        components?.queryItems = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "redirect_uri", value: redirect),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: scope),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "access_type", value: "offline"),
            URLQueryItem(name: "prompt", value: "consent"),
        ]
        return components?.url
    }

    /// The code in the browser's redirect request (`GET /?code=…&state=… HTTP/1.1`), checked against `state`.
    static func code(fromRequest request: String, state: String) -> Result<String, Failure> {
        let line = request.split(separator: "\r\n", maxSplits: 1).first.map(String.init) ?? request
        let parts = line.split(separator: " ")
        guard parts.count >= 2, let url = URLComponents(string: "http://127.0.0.1" + parts[1]) else {
            return .failure(.noCode)
        }
        let items = Dictionary(
            (url.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { first, _ in first })
        if let error = items["error"] { return .failure(.denied(error)) }
        guard items["state"] == state else { return .failure(.stateMismatch) }
        guard let code = items["code"], !code.isEmpty else { return .failure(.noCode) }
        return .success(code)
    }

    /// The form body of a token request.
    static func formBody(_ fields: [(String, String)]) -> Data {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let pairs = fields.map { name, value in
            "\(name)=\(value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")"
        }
        return Data(pairs.joined(separator: "&").utf8)
    }

    /// The person's own OAuth client, from Settings.
    struct Client: Sendable {
        let id: String
        let secret: String
    }

    static func exchange(code: String, verifier: String, redirect: String, client: Client, session: URLSession)
        async throws -> Tokens
    {
        try await token(
            [
                ("code", code), ("code_verifier", verifier), ("redirect_uri", redirect), ("client_id", client.id),
                ("client_secret", client.secret), ("grant_type", "authorization_code"),
            ], session: session)
    }

    static func refresh(token refresh: String, clientID: String, secret: String, session: URLSession) async throws
        -> Tokens
    {
        let fresh = try await token(
            [
                ("refresh_token", refresh), ("client_id", clientID), ("client_secret", secret),
                ("grant_type", "refresh_token"),
            ], session: session)
        // Google returns no new refresh token on refresh; keep the one we have.
        return Tokens(access: fresh.access, refresh: fresh.refresh ?? refresh, expires: fresh.expires)
    }

    private static func token(_ fields: [(String, String)], session: URLSession) async throws -> Tokens {
        guard let url = URL(string: tokenEndpoint) else { throw Failure.token("bad endpoint") }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = formBody(fields)
        let (data, response) = try await session.data(for: request)
        return try parseTokens(data, status: (response as? HTTPURLResponse)?.statusCode ?? 0, now: Date())
    }

    static func parseTokens(_ data: Data, status: Int, now: Date) throws -> Tokens {
        let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        guard status == 200, let access = object["access_token"] as? String, !access.isEmpty else {
            throw Failure.token((object["error"] as? String) ?? "HTTP \(status)")
        }
        let lifetime = (object["expires_in"] as? NSNumber)?.doubleValue ?? 3600
        return Tokens(
            access: access, refresh: object["refresh_token"] as? String,
            expires: now.addingTimeInterval(max(60, lifetime - 60)))
    }
}

/// A one-shot HTTP listener on 127.0.0.1 for Google's redirect: it answers the first request with a short page
/// and hands back the request text. Nothing else is served, and it stops after that request or a timeout.
final class GmailLoopback: @unchecked Sendable {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "daily-workspace.gmail-loopback")
    private let lock = NSLock()
    private var continuation: CheckedContinuation<String, Error>?
    private var finished = false
    /// An answer that arrived before `request()` was waiting.
    private var pending: Result<String, Error>?

    init() throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
    }

    /// Starts listening and returns the redirect URI (`http://127.0.0.1:<port>`).
    func start() async throws -> String {
        try await withCheckedThrowingContinuation { (ready: CheckedContinuation<String, Error>) in
            let once = Once()
            listener.stateUpdateHandler = { [listener] state in
                switch state {
                case .ready:
                    guard let port = listener.port?.rawValue else { return }
                    once.run { ready.resume(returning: "http://127.0.0.1:\(port)") }
                case .failed, .cancelled:
                    once.run { ready.resume(throwing: GmailOAuth.Failure.listener) }
                default: break
                }
            }
            listener.newConnectionHandler = { [weak self] connection in self?.serve(connection) }
            listener.start(queue: queue)
        }
    }

    /// Waits for the browser's request, at most `timeout` seconds.
    func request(timeout: TimeInterval = 300) async throws -> String {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (waiting: CheckedContinuation<String, Error>) in
                // The browser may have answered before anyone waited: hand that answer over at once.
                let early: Result<String, Error>? = lock.withLock {
                    if let pending { return pending }
                    continuation = waiting
                    return nil
                }
                if let early {
                    waiting.resume(with: early)
                    return
                }
                queue.asyncAfter(deadline: .now() + timeout) { [weak self] in
                    self?.finish(.failure(GmailOAuth.Failure.denied("timed out")))
                }
            }
        } onCancel: {
            finish(.failure(CancellationError()))
        }
    }

    /// Stops listening and ends a pending `request()` with `CancellationError`.
    func stop() {
        listener.cancel()
        finish(.failure(CancellationError()))
    }

    private func serve(_ connection: NWConnection) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, _, _ in
            let text = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            let body =
                "<!doctype html><meta charset=utf-8><title>Daily Workspace</title>"
                + "<p style=\"font:16px -apple-system;margin:3em\">Gmail sign-in finished. You can close this tab.</p>"
            let response =
                "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: "
                + "\(body.utf8.count)\r\nConnection: close\r\n\r\n" + body
            connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in connection.cancel() })
            self?.finish(.success(text))
        }
    }

    private func finish(_ result: Result<String, Error>) {
        let waiting: CheckedContinuation<String, Error>? = lock.withLock {
            guard !finished else { return nil }
            finished = true
            guard let continuation else {
                pending = result
                return nil
            }
            self.continuation = nil
            return continuation
        }
        listener.cancel()
        waiting?.resume(with: result)
    }
}

/// Runs its block once, from any thread.
private final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false

    func run(_ block: () -> Void) {
        let first = lock.withLock {
            defer { done = true }
            return !done
        }
        if first { block() }
    }
}
