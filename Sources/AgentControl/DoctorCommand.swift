import AgentSessionsCore
import Foundation

/// `agentctl doctor`: is each agent reporting, is the store healthy, is anything stuck in the spool.
enum DoctorCommand {
    static func run(_ arguments: [String]) -> Int32 {
        let paths = AgentPaths.fromEnvironment()
        let now = Clock.nowMilliseconds()
        let reader = try? AgentStoreReader(paths: paths)
        let snapshot = AgentSessionsSnapshot.load(paths: paths, terminals: nil, now: now)
        var live: [AgentKind: Int] = [:]
        for session in snapshot.sessions where [.running, .attention, .idle, .stale].contains(session.state) {
            live[session.agent, default: 0] += 1
        }
        let coverage = Coverage.report(paths: paths, reader: reader, liveSessions: live, now: now)
        let spooled = Spool.count(paths.spool)
        if arguments.contains("--json") {
            struct Output: Encodable {
                var database: String
                var store: String
                var schema: Int?
                var spooled: Int
                var priceTableAsOf: String
                var agents: [AgentCoverage]
            }
            ReportCommands.printJSON(
                Output(
                    database: paths.database.path, store: String(describing: snapshot.storeStatus),
                    schema: reader?.schemaVersion, spooled: spooled, priceTableAsOf: PriceTable.asOf,
                    agents: coverage))
            return 0
        }
        print(
            "store     \(paths.database.path) — \(snapshot.storeStatus)\(reader.map { ", schema \($0.schemaVersion)" } ?? "")"
        )
        print("spool     \(spooled) waiting")
        print("prices    as of \(PriceTable.asOf)")
        for item in coverage {
            let last = item.lastEventMs.map { "last event \(Format.age(now - $0)) ago" } ?? "no events"
            print(
                [
                    item.agent.label.padding(12), item.state.rawValue.padding(18), last.padding(24),
                    "\(item.logFiles) logs".padding(10), "\(item.liveSessions) live", item.note.map { "— \($0)" } ?? "",
                ].joined(separator: " "))
        }
        return 0
    }
}

extension Format {
    static func age(_ milliseconds: Int64) -> String {
        let seconds = milliseconds / 1000
        switch seconds {
        case ..<60: return "\(seconds)s"
        case ..<3600: return "\(seconds / 60)m"
        case ..<86_400: return "\(seconds / 3600)h"
        default: return "\(seconds / 86_400)d"
        }
    }
}
