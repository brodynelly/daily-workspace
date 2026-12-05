import AgentSessionsCore
import Darwin
import Foundation

/// `agentctl hook <claude|codex>` and `agentctl event`: called by agents on every state change.
///
/// Contract with the agent: print nothing, always exit 0, finish within 800 ms. The deadline is a
/// real-time timer that exits the process; SQLite rolls back an interrupted transaction, and anything
/// not yet stored is in the spool for the next writer.
enum HookCommand {
    static let maxInput = 256 * 1024

    static func run(hookAgent: String?) -> Int32 {
        armDeadline(milliseconds: 800)
        let input = readInput()
        let environment = IngestEnvironment(
            variables: ProcessInfo.processInfo.environment, parentPID: getppid(),
            ownStartMicros: ownStartMicros(), processes: SystemProcesses(),
            claudeRegistry: { ClaudeRegistry.read(directory: AgentPaths.fromEnvironment().claudeRegistry) })
        let outcome: IngestOutcome?
        if let hookAgent {
            outcome = AgentKind(rawValue: hookAgent).flatMap {
                EventIngest.hook(agent: $0, input: input, environment: environment)
            }
        } else {
            outcome = EventIngest.adapter(input: input, environment: environment)
        }
        guard let outcome else { return 0 }
        record(outcome, paths: AgentPaths.fromEnvironment())
        return 0
    }

    static func record(_ outcome: IngestOutcome, paths: AgentPaths) {
        let now = Clock.nowMilliseconds()
        let resolvesOnly = outcome.resolvesAttentionOnly == true
        // Skip a pure resolution only when nothing is spooled: a spooled attention event for this session
        // would otherwise be drained later, after its resolution was dropped.
        if resolvesOnly, Spool.count(paths.spool) == 0, !awaitsUser(outcome.patch, paths: paths) {
            return
        }
        do {
            let store = try AgentStore(paths: paths, busyTimeoutMilliseconds: 250)
            let drained = Spool.drain(paths.spool, into: store, nowMs: now)
            // Something still queued may be this session's own prompt, so a resolution waits behind it.
            if resolvesOnly, Spool.count(paths.spool) > 0 {
                Spool.write(outcome, to: paths.spool)
                if drained > 0 { AgentStore.postChange() }
                return
            }
            // A resolution changes this session only if it is still in attention (enforced by the UPDATE).
            let wrote = try store.apply(outcome, nowMs: now)
            if wrote || drained > 0 { AgentStore.postChange() }
            if let transcript = outcome.catchUpTranscript {
                _ = LogScanner(store: store, paths: paths).scan(
                    transcript: transcript, agent: outcome.patch.agent, budget: .hook())
                AgentStore.postChange()
            }
        } catch {
            Spool.write(outcome, to: paths.spool)
        }
    }

    /// A read-only check, so the common case (a tool call in a running session) never takes the write lock.
    static func awaitsUser(_ patch: SessionPatch, paths: AgentPaths) -> Bool {
        guard let reader = try? AgentStoreReader(paths: paths),
            let stored = try? reader.session(agent: patch.agent, sessionID: patch.sessionID)
        else { return false }
        return stored.state == .attention
    }

    private static func readInput() -> Data {
        let data = (try? FileHandle.standardInput.read(upToCount: maxInput + 1)) ?? nil
        guard let data, data.count <= maxInput else { return Data() }
        return data
    }

    private static func ownStartMicros() -> Int64 {
        SystemProcesses().snapshot(pid: getpid())?.startMicros ?? Clock.nowMicroseconds()
    }

    private static func armDeadline(milliseconds: Int) {
        signal(SIGALRM) { _ in _exit(0) }
        var timer = itimerval(
            it_interval: timeval(tv_sec: 0, tv_usec: 0),
            it_value: timeval(tv_sec: milliseconds / 1000, tv_usec: Int32((milliseconds % 1000) * 1000)))
        setitimer(ITIMER_REAL, &timer, nil)
    }
}
