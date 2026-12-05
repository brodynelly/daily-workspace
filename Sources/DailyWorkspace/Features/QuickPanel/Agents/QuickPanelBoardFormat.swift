import AgentSessionsCore
import SwiftUI

/// Text for the session board. Pure, so it is tested without views.
enum QuickPanelBoardFormat {
    static func duration(_ milliseconds: Int64) -> String {
        let seconds = max(0, milliseconds / 1000)
        switch seconds {
        case ..<60: return "\(seconds)s"
        case ..<3600: return "\(seconds / 60)m"
        case ..<86_400: return "\(seconds / 3600)h \(seconds % 3600 / 60)m"
        default: return "\(seconds / 86_400)d \(seconds % 86_400 / 3600)h"
        }
    }

    static func percent(_ fraction: Double) -> String {
        fraction > 0 && fraction < 0.001 ? "<0.1%" : String(format: "%.1f%%", fraction * 100)
    }

    static func clock(_ milliseconds: Int64?) -> String {
        guard let milliseconds else { return "—" }
        let date = Date(timeIntervalSince1970: Double(milliseconds) / 1000)
        let sameDay = Calendar.current.isDateInToday(date)
        return date.formatted(date: sameDay ? .omitted : .abbreviated, time: .shortened)
    }

    static func bytes(_ count: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: count, countStyle: .file)
    }

    static func home(_ path: String) -> String {
        QuickPanelAgentSessionRows.short(path, home: FileManager.default.homeDirectoryForCurrentUser.path)
    }

    static func describe(_ error: AgentStoreReadError) -> String {
        switch error {
        case .uninitialized: "the usage store isn't set up yet (run `agentctl scan`)"
        case .unsupported(let detail): "the usage store is newer than this app (\(detail))"
        case .unsafe(let detail): "the usage store was refused (\(detail))"
        case .failed(let detail): detail
        }
    }

    static func color(_ state: LiveState) -> Color {
        typealias Ink = QuickPanelPascalSkin.Ink
        switch state {
        case .attention: return Ink.coral
        case .running: return Ink.cyan
        case .stale: return Ink.gold
        default: return Ink.meta
        }
    }

    /// Label/value pairs for the details box, in reading order; absent facts are left out.
    static func details(_ data: QuickPanelSessionBoardData) -> [(String, String)] {
        let session = data.session
        let statistics = data.statistics
        var items: [(String, String)] = [("session", session.sessionID)]
        if let pid = session.pid { items.append(("process", "pid \(pid)")) }
        items.append(("location", location(session)))
        items.append(("state from", stateSource(session)))
        if let started = session.startedMs ?? statistics.firstMs {
            items.append(("started", clock(started)))
        }
        if let ended = data.stored?.endedMs {
            items.append(("ended", clock(ended) + (data.stored?.endReason.map { " · \($0)" } ?? "")))
        }
        if statistics.largestResponseTokens > 0 {
            items.append(
                ("largest request", QuickPanelAgentSessionRows.tokens(statistics.largestResponseTokens) + " tokens"))
        }
        if let transcript = data.stored?.transcriptPath {
            items.append(("transcript", home(transcript) + (data.transcriptBytes.map { " · \(bytes($0))" } ?? "")))
        }
        for limit in data.rateLimits {
            let used = limit.usedFraction.map { percent($0) + " used" } ?? "usage unknown"
            let resets = limit.resetsAtMs.map { " · resets " + clock($0) } ?? ""
            let plan = limit.plan.map { " \($0)" } ?? ""
            items.append(("\(limit.window) limit", "\(limit.limitID)\(plan) · \(used)\(resets)"))
        }
        return items
    }

    static func location(_ session: MergedSession) -> String {
        var parts = [QuickPanelAgentSessionRows.surfaceLabel(session)]
        if let block = session.location.rexBlock { parts.append("Rex block \(block)") }
        if let pane = session.location.tmuxPane { parts.append("tmux \(pane)") }
        if session.location.ambiguous { parts.append("shared process, window may be another session's") }
        let text = parts.filter { !$0.isEmpty }.joined(separator: " · ")
        return text.isEmpty ? "unknown" : text
    }

    static func stateSource(_ session: MergedSession) -> String {
        let native = session.nativeState.map { " (\($0))" } ?? ""
        switch session.stateSource {
        case "registry": return "Claude's live session registry\(native)"
        case "hook": return "the agent's hooks\(native)"
        case "adapter": return "the agent's adapter\(native)"
        default: return "its log only: no live status reported"
        }
    }
}
