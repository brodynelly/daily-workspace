import AgentSessionsCore
import Foundation

/// `agentctl stats <agent>:<session-id> [--json]`: the statistics the app's session board shows,
/// for scripts and for checking the board against the store.
enum StatsCommand {
    static func run(_ arguments: [String]) -> Int32 {
        guard let target = arguments.first(where: { !$0.hasPrefix("--") }),
            let colon = target.firstIndex(of: ":"),
            let agent = AgentKind(rawValue: String(target[..<colon]))
        else {
            FileHandle.standardError.write(Data("usage: agentctl stats <agent>:<session-id> [--json]\n".utf8))
            return 64
        }
        let sessionID = String(target[target.index(after: colon)...])
        let reader: AgentStoreReader
        do { reader = try AgentStoreReader(paths: AgentPaths.fromEnvironment()) } catch {
            FileHandle.standardError.write(Data("agentctl stats: \(error)\n".utf8))
            return 1
        }
        let stored = try? reader.session(agent: agent, sessionID: sessionID)
        guard let records = try? reader.usage(fromMs: 0, agent: agent, sessionID: sessionID) else { return 1 }
        let statistics = SessionStatistics.build(records, contextWindow: stored?.contextWindow, model: stored?.model)
        if arguments.contains("--json") {
            ReportCommands.printJSON(statistics)
        } else {
            print(text(statistics, model: stored?.model))
        }
        return 0
    }

    static func text(_ statistics: SessionStatistics, model: String?) -> String {
        let totals = statistics.totals
        let tokens = totals.tokens
        var lines = [
            "model     \(model ?? "unknown")",
            "tokens    \(Format.tokens(tokens.total)) in \(totals.responses) responses",
            "  input \(Format.tokens(tokens.input)) · cache read \(Format.tokens(tokens.cacheRead)) · cache write "
                + "\(Format.tokens(tokens.cacheWriteShort + tokens.cacheWriteLong)) · output \(Format.tokens(tokens.output))"
                + " (reasoning \(Format.tokens(tokens.reasoning)))",
            "cost      \(Format.usd(totals.knownUSD, estimated: totals.estimatedUSD > 0))"
                + (totals.unpricedResponses > 0 ? " + \(totals.unpricedResponses) unpriced" : ""),
            "cache     " + (statistics.cacheHitRate.map { String(format: "%.1f%% hit", $0 * 100) } ?? "—"),
            "context   " + (statistics.latestPromptTokens.map { Format.tokens($0) } ?? "—")
                + (statistics.contextWindow.map { " of \(Format.tokens($0))" } ?? " (window unknown)")
                + " · peak \(Format.tokens(statistics.peakPromptTokens))",
            "active    \(Format.age(statistics.activeMs)) of \(Format.age(statistics.wallMs)) wall",
        ]
        for group in statistics.byModel {
            lines.append("model     \(group.label): \(Format.tokens(group.totals.tokens.total))")
        }
        for group in statistics.byThread where group.label != "main" {
            lines.append("thread    \(group.label): \(Format.tokens(group.totals.tokens.total))")
        }
        return lines.joined(separator: "\n")
    }
}
