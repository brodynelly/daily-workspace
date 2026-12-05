import DailyCore
import Foundation

/// The log line of each `lu` call (`LuunaCLIReader.run`). It never holds a project or record ID, the
/// environment, the token or any runtime output.
extension LuunaCLIReader {
    static func logCall(_ command: String, exitStatus: Int32?, elapsed: Duration, failure: LuunaReadFailure?) {
        let line = callSummary(command, exitStatus: exitStatus, elapsed: elapsed, failure: failure)
        if failure == nil {
            Log.luuna.info("\(line, privacy: .public)")
        } else {
            Log.luuna.error("\(line, privacy: .public)")
        }
    }

    /// One CLI call as a log line: `lu health: exit 0 in 84 ms` or `lu home: no exit (timed out) after 10000 ms`.
    static func callSummary(_ command: String, exitStatus: Int32?, elapsed: Duration, failure: LuunaReadFailure?)
        -> String
    {
        let milliseconds = Int(
            elapsed.components.seconds * 1_000 + elapsed.components.attoseconds / 1_000_000_000_000_000)
        let exit = exitStatus.map { "exit \($0)" } ?? "no exit"
        let reason = failure.map { " (\(failureLabel($0)))" } ?? ""
        return "lu \(command): \(exit)\(reason) in \(milliseconds) ms"
    }

    /// A failure without any runtime text.
    static func failureLabel(_ failure: LuunaReadFailure) -> String {
        switch failure {
        case .refused(let refusal): return "refused, HTTP \(refusal.status)"
        case .unauthorized: return "unauthorized"
        case .unsupported: return "unsupported"
        case .undecodable: return "undecodable"
        case .unavailable(.timedOut): return "timed out"
        case .unavailable(.cannotConnect): return "cannot connect"
        case .unavailable(.busy): return "busy"
        case .unavailable(.shuttingDown): return "shutting down"
        case .unavailable(.serverError(let status)): return "server error, HTTP \(status)"
        case .unavailable(let reason): return "unavailable: \(reason)"
        }
    }
}
