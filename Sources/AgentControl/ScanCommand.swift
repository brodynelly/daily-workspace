import AgentSessionsCore
import Foundation

/// `agentctl scan`: reconciles every agent's logs with the store. Safe to run any time and repeatedly;
/// a second run with no new log bytes inserts nothing.
enum ScanCommand {
    static func run(_ arguments: [String]) -> Int32 {
        var agents: Set<AgentKind> = []
        var json = false
        var index = 0
        while index < arguments.count {
            switch arguments[index] {
            case "--json": json = true
            case "--agent":
                index += 1
                guard index < arguments.count, let agent = AgentKind(rawValue: arguments[index]) else {
                    return fail("unknown agent")
                }
                agents.insert(agent)
            default: return fail("unknown option \(arguments[index])")
            }
            index += 1
        }
        let paths = AgentPaths.fromEnvironment()
        let store: AgentStore
        do { store = try AgentStore(paths: paths, busyTimeoutMilliseconds: 5000) } catch {
            return fail("cannot open store: \(error)")
        }
        let started = DispatchTime.now().uptimeNanoseconds
        Spool.drain(paths.spool, into: store, nowMs: Clock.nowMilliseconds())
        let report = LogScanner(store: store, paths: paths).scan(
            agents: agents.isEmpty ? Set(AgentKind.allCases) : agents)
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - started) / 1e9
        AgentStore.postChange()
        if json {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            if let data = try? encoder.encode(report) { print(String(bytes: data, encoding: .utf8) ?? "") }
        } else {
            print(
                "files \(report.filesSeen) (read \(report.filesRead), unchanged \(report.filesUnchanged)), "
                    + "bytes \(report.bytesRead), records \(report.records), inserted \(report.inserted), "
                    + "conflicts \(report.conflicts), compressed skipped \(report.skippedCompressed), "
                    + String(format: "%.2fs", elapsed))
            for error in report.errors { FileHandle.standardError.write(Data("error: \(error)\n".utf8)) }
        }
        return report.errors.isEmpty ? 0 : 1
    }

    static func fail(_ message: String) -> Int32 {
        FileHandle.standardError.write(Data("agentctl scan: \(message)\n".utf8))
        return 64
    }
}
