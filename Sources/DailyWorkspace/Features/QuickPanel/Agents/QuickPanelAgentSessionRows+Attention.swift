import AgentSessionsCore
import Foundation

/// Attention rows from agent sessions, and the coverage note that keeps "no attention" honest.
extension QuickPanelAgentSessionRows {
    static let attentionGroup = "Attention"

    /// One row per session waiting on you. The live snapshot's copy is preferred because it knows the
    /// session's Kitty window; sessions whose window SketchyBar already lists are left out.
    static func attentionRows(
        _ waiting: [MergedSession], live: AgentSessionsSnapshot?, excludingKittyWindows: Set<UInt64>, home: String
    ) -> [QuickPanelDataRow] {
        waiting.compactMap { session in
            let current = live?.sessions.first { $0.id == session.id } ?? session
            if let window = current.location.kittyWindowID, excludingKittyWindows.contains(window) { return nil }
            var row = row(for: current, usage: live?.usage[current.id], home: home)
            row = QuickPanelDataRow(
                id: "attention-session:\(current.id)", title: row.title, detail: row.detail,
                group: "\(attentionGroup) · \(current.agent.label)", badge: badge(current), action: row.action)
            row.status = LiveState.attention.rawValue
            row.path = current.cwd ?? ""
            return row
        }
    }

    /// Which agents can't ask for attention because nothing reports their state: Kitty agent tabs that no
    /// reporting session claims. Without this, "no agents asking for attention" would also cover agents
    /// the panel simply can't see.
    static func attentionCoverage(snapshot: AgentSessionsSnapshot?, kittyRows: [QuickPanelDataRow])
        -> [QuickPanelDataRow]
    {
        let claimed = Set(snapshot?.sessions.compactMap(\.location.kittyWindowID) ?? [])
        return kittyRows.compactMap { kitty in
            guard case .focusAgent(let window)? = kitty.action, !claimed.contains(window),
                kitty.status.isEmpty || kitty.status == "unknown"
            else { return nil }
            let name = kitty.badge.isEmpty ? "Agent" : kitty.badge
            var row = QuickPanelDataRow(
                id: "attention-coverage:\(window)", title: "\(name) in Kitty \(window) can't ask for attention yet",
                detail: "It isn't reporting its state: its adapter isn't installed", group: "Not reporting",
                badge: "not reporting", action: kitty.action)
            row.status = "not reporting"
            return row
        }
    }
}
