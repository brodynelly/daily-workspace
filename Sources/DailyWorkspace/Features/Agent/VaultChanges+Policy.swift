import DailyCore
import Foundation

extension VaultChanges {
    // MARK: Policy

    /// The run origin of a "Snapshot to vault" proposal; such changes always wait for review.
    static let snapshotOrigin = "luuna snapshot"

    /// Why `change` must wait for review, or nil when the policy applies it now.
    func reviewReason(_ change: VaultChange, run: AgentRunContext, limits: AgentSettings) -> String? {
        let added = LineDiff(before: change.before ?? "", after: change.after).lines.compactMap { line -> String? in
            if case .added(let text) = line { return text }
            return nil
        }.joined(separator: "\n")
        if run.origin == Self.snapshotOrigin { return "Luuna snapshots are always reviewed" }
        if limits.writeApproval == .review { return "every change is reviewed" }
        // In every mode a person reviews rewrites of existing text.
        if change.kind == .edit { return "edits to existing text are always reviewed" }
        if limits.writeApproval == .autoApplyFolders, !limits.isAutoApplyFolder(change.path) {
            return "it is outside the auto-apply folders"
        }
        // Links and embeds in model-written text can leak data or pull in other notes when rendered.
        if Self.addsLinkOrEmbed(added) { return "it adds a link or embed" }
        if autoApplied[run.id, default: 0] >= limits.maxAutoWritesPerRun {
            return "this run reached its limit of \(limits.maxAutoWritesPerRun) automatic changes"
        }
        return nil
    }
}
