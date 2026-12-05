import DailyCore
import Foundation
import Network

/// One stream to Luuna's agent socket, carrying newline-delimited JSON. Tests use an in-memory fake.
protocol LuunaAgentConnection: AnyObject, Sendable {
    /// Send one compact JSON message; the newline is added here.
    func send(_ message: Data) async throws
    /// The next complete line, or nil once the host closed the stream. Cancelling the waiting task throws
    /// `CancellationError` and leaves the connection open, so a `cancel` can still be sent on it.
    func receive() async throws -> Data?
    func close()
}

/// Opens connections to the agent socket.
protocol LuunaAgentConnecting: Sendable {
    func connect(to socketPath: String) async throws -> any LuunaAgentConnection
}

/// Why the agent socket could not be used. Carries no content.
enum LuunaAgentLinkError: Error, Equatable {
    /// No socket file at the path, or nothing listening on it: Luuna's agent host isn't running.
    case notListening
    /// The socket refused this process: another user's socket, permissions, or the host's peer check (an
    /// `unauthorized` error before `hello_ok`).
    case refused
    case timedOut
    /// The host closed the stream or the connection failed mid-conversation.
    case dropped
    /// A host line passed the 64 MiB inbound cap or was not valid protocol JSON.
    case malformed
    /// An outgoing message passed the host's 4 MiB line cap; nothing was sent.
    case messageTooLarge
}

/// `NWConnection` to `NWEndpoint.unix(path:)`. Received bytes go through `JSONLFramer` (64 MiB per line read, 4 MiB
/// per line sent).
struct UnixSocketAgentConnector: LuunaAgentConnecting {
    var timeout: TimeInterval = 5

    func connect(to socketPath: String) async throws -> any LuunaAgentConnection {
        try await UnixSocketAgentConnection.open(path: socketPath, timeout: timeout)
    }
}

final class UnixSocketAgentConnection: LuunaAgentConnection, @unchecked Sendable {
    private let connection: NWConnection
    private let queue = DispatchQueue(label: "app.dailyworkspace.luuna-agent")
    private let lock = NSLock()
    private var framer = JSONLFramer(maxLineBytes: JSONLFramer.maxInboundLineBytes)
    private var lines: [Data] = []
    private var waiter: CheckedContinuation<Data?, Error>?
    private var failure: LuunaAgentLinkError?
    private var ended = false

    private static let chunk = 64 * 1024

    private init(connection: NWConnection) {
        self.connection = connection
    }

    static func open(path: String, timeout: TimeInterval) async throws -> UnixSocketAgentConnection {
        let link = UnixSocketAgentConnection(connection: NWConnection(to: .unix(path: path), using: .tcp))
        try await link.start(timeout: timeout)
        link.receiveNext()
        return link
    }

    /// Waits for `ready`. `waiting` counts as failure: for a Unix socket it means nothing is listening, and the
    /// app never waits for (or starts) the runtime.
    private func start(timeout: TimeInterval) async throws {
        let gate = ResumeOnce()
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            gate.set(continuation)
            connection.stateUpdateHandler = { [weak self] state in
                switch state {
                case .ready: gate.resume(.success(()))
                case .waiting(let error), .failed(let error):
                    gate.resume(.failure(Self.classify(error)))
                    self?.connection.cancel()
                case .cancelled: gate.resume(.failure(LuunaAgentLinkError.dropped))
                default: break
                }
            }
            connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + timeout) { [weak self] in
                gate.resume(.failure(LuunaAgentLinkError.timedOut))
                if self?.connection.state != .ready { self?.connection.cancel() }
            }
        }
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled: self?.finish(failure: .dropped)
            default: break
            }
        }
    }

    static func classify(_ error: NWError) -> LuunaAgentLinkError {
        guard case .posix(let code) = error else { return .notListening }
        switch code {
        case .EACCES, .EPERM: return .refused
        case .ETIMEDOUT: return .timedOut
        default: return .notListening  // ENOENT, ECONNREFUSED, ENOTSOCK and the like
        }
    }

    /// One outgoing line, or the link error for a message that can't be one.
    static func frame(_ message: Data) throws -> Data {
        do {
            return try JSONLFramer.frame(message)
        } catch JSONLFramer.Failure.lineTooLong {
            throw LuunaAgentLinkError.messageTooLarge
        } catch {
            throw LuunaAgentLinkError.malformed
        }
    }

    func send(_ message: Data) async throws {
        let framed = try Self.frame(message)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.send(
                content: framed,
                completion: .contentProcessed { error in
                    if error == nil {
                        continuation.resume()
                    } else {
                        continuation.resume(throwing: LuunaAgentLinkError.dropped)
                    }
                })
        }
    }

    func receive() async throws -> Data? {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data?, Error>) in
                let ready: Result<Data?, Error>? = lock.withLock {
                    if !lines.isEmpty { return .success(lines.removeFirst()) }
                    if let failure { return .failure(failure) }
                    if ended { return .success(nil) }
                    // Checked under the lock: a cancel that ran before this point finds no waiter to resume.
                    if Task.isCancelled { return .failure(CancellationError()) }
                    waiter = continuation
                    return nil
                }
                if let ready { continuation.resume(with: ready) }
            }
        } onCancel: {
            let waiting: CheckedContinuation<Data?, Error>? = lock.withLock {
                defer { waiter = nil }
                return waiter
            }
            waiting?.resume(throwing: CancellationError())
        }
    }

    func close() {
        connection.cancel()
    }

    private func receiveNext() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: Self.chunk) { [weak self] data, _, end, error in
            guard let self else { return }
            if let data, !data.isEmpty {
                do {
                    let complete = try lock.withLock { try self.framer.push(data) }
                    deliver(complete)
                } catch {
                    finish(failure: .malformed)
                    connection.cancel()
                    return
                }
            }
            if error != nil {
                finish(failure: .dropped)
            } else if end {
                finish(failure: nil)
            } else {
                receiveNext()
            }
        }
    }

    private func deliver(_ complete: [Data]) {
        guard !complete.isEmpty else { return }
        let waiting: (CheckedContinuation<Data?, Error>, Data)? = lock.withLock {
            lines += complete
            guard let waiter else { return nil }
            self.waiter = nil
            return (waiter, lines.removeFirst())
        }
        if let waiting { waiting.0.resume(returning: waiting.1) }
    }

    /// End of stream (`failure` nil) or a failed connection. Lines already received are still handed out first.
    private func finish(failure: LuunaAgentLinkError?) {
        let waiting: CheckedContinuation<Data?, Error>? = lock.withLock {
            if failure == nil {
                ended = true
            } else if self.failure == nil {
                self.failure = failure
            }
            guard lines.isEmpty, let waiter else { return nil }
            self.waiter = nil
            return waiter
        }
        if let failure {
            waiting?.resume(throwing: failure)
        } else {
            waiting?.resume(returning: nil)
        }
    }
}

/// Resumes a connect continuation exactly once (ready, failure or timeout, whichever comes first).
private final class ResumeOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, Error>?

    func set(_ continuation: CheckedContinuation<Void, Error>) {
        lock.withLock { self.continuation = continuation }
    }

    func resume(_ result: Result<Void, Error>) {
        let taken: CheckedContinuation<Void, Error>? = lock.withLock {
            defer { continuation = nil }
            return continuation
        }
        taken?.resume(with: result)
    }
}
