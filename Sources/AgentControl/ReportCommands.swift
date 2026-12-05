import AgentSessionsCore
import Foundation

/// `agentctl list`, `agentctl usage` and `agentctl doctor`: read-only views of the store.
enum ReportCommands {
    static func list(_ arguments: [String]) -> Int32 {
        let json = arguments.contains("--json")
        let snapshot = AgentSessionsSnapshot.load(
            paths: AgentPaths.fromEnvironment(), terminals: KittyInventory.windows())
        if json {
            struct Output: Encodable {
                var store: String
                var kitty: Bool
                var sessions: [MergedSession]
                var usage: [String: SessionUsage]
            }
            printJSON(
                Output(
                    store: String(describing: snapshot.storeStatus), kitty: snapshot.kittyAvailable,
                    sessions: snapshot.sessions, usage: snapshot.usage))
            return 0
        }
        if snapshot.storeStatus != .available { print("store: \(snapshot.storeStatus)") }
        for session in snapshot.sessions {
            let usage = snapshot.usage[session.id]
            let cost = usage.map { Format.usd($0.knownUSD, estimated: $0.hasEstimate) } ?? ""
            let tokens = usage.map { Format.tokens($0.tokens.total) } ?? ""
            let place = session.location.kittyWindowID.map { "kitty:\($0)" } ?? session.surface.rawValue
            print(
                [
                    session.agent.shortLabel.padding(6), session.state.rawValue.padding(9),
                    (session.reason ?? "").padding(10), place.padding(16), tokens.padding(8), cost.padding(10),
                    Format.home(session.cwd ?? ""),
                ].joined(separator: " "))
        }
        return 0
    }

    static func usage(_ arguments: [String]) -> Int32 {
        var days = 7
        if let index = arguments.firstIndex(of: "--days"), index + 1 < arguments.count,
            let value = Int(arguments[index + 1]), value > 0
        {
            days = value
        }
        let paths = AgentPaths.fromEnvironment()
        let reader: AgentStoreReader
        do { reader = try AgentStoreReader(paths: paths) } catch {
            FileHandle.standardError.write(Data("agentctl usage: \(error)\n".utf8))
            return 1
        }
        let from = UsageSummary.startOfDay(daysBack: days - 1)
        let now = Clock.nowMilliseconds()
        guard let records = try? reader.usage(fromMs: from, toMs: now + 1) else { return 1 }
        let summary = UsageSummary.build(records, fromMs: from, toMs: now)
        if arguments.contains("--json") {
            printJSON(summary)
            return 0
        }
        print("Last \(days) day(s); prices as of \(summary.priceTableAsOf), estimates are API-equivalent")
        for group in summary.byModel {
            let totals = group.totals
            print(
                [
                    group.agent.shortLabel.padding(6), group.model.padding(30),
                    Format.tokens(totals.tokens.total).padding(8),
                    Format.usd(totals.knownUSD, estimated: totals.estimatedUSD > 0).padding(12),
                    totals.unpricedResponses > 0 ? "\(totals.unpricedResponses) unpriced" : "",
                ].joined(separator: " "))
        }
        let total = summary.totals
        print(
            "total  \(Format.tokens(total.tokens.total))  \(Format.usd(total.knownUSD, estimated: total.estimatedUSD > 0))"
        )
        for limit in (try? reader.rateLimits()) ?? [] {
            let used = limit.usedFraction.map { String(format: "%.0f%%", $0 * 100) } ?? "?"
            print("limit  \(limit.agent.shortLabel) \(limit.limitID)/\(limit.window): \(used) used")
        }
        return 0
    }

    static func printJSON<T: Encodable>(_ value: T) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        if let data = try? encoder.encode(value) { print(String(bytes: data, encoding: .utf8) ?? "") }
    }
}

enum Format {
    static func tokens(_ count: Int64) -> String {
        switch count {
        case 1_000_000_000...: String(format: "%.1fB", Double(count) / 1e9)
        case 1_000_000...: String(format: "%.1fM", Double(count) / 1e6)
        case 1000...: String(format: "%.1fK", Double(count) / 1e3)
        default: String(count)
        }
    }

    static func usd(_ amount: Double, estimated: Bool) -> String {
        (estimated ? "~" : "") + String(format: "$%.2f", amount)
    }

    static func home(_ path: String) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return path.hasPrefix(home) ? "~" + path.dropFirst(home.count) : path
    }
}

extension String {
    func padding(_ width: Int) -> String {
        count >= width ? self : self + String(repeating: " ", count: width - count)
    }
}
