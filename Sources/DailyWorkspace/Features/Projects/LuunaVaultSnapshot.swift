import DailyCore
import Foundation

/// "Snapshot to vault" (approved 2026-12-05): the selected Luuna project's Board, Expertise, Prompts and Roots, as
/// last read from the runtime, proposed as generated Markdown under `01-projects/<hub folder>/luuna/`. It runs only
/// from its button, never on a schedule, and every file goes through `VaultChanges` as a change that always waits
/// for review (`VaultChanges.snapshotOrigin`), so nothing reaches the vault until Brody applies it in Changes. Only
/// a view read successfully in the current session, for this very project, is proposed; the others are reported as
/// skipped with the reason. Nothing is written to Luuna.
@MainActor
enum LuunaVaultSnapshot {
    struct Report: Equatable {
        /// Paths now waiting for review.
        var proposed: [String] = []
        /// Views not proposed, each with why.
        var skipped: [String] = []

        var summary: String {
            var lines: [String] = []
            if !proposed.isEmpty {
                lines.append(
                    (proposed.count == 1 ? "1 snapshot waits" : "\(proposed.count) snapshots wait")
                        + " for your review in the Assistant’s Changes. Nothing is in the vault until you apply it.")
            }
            if !skipped.isEmpty { lines.append("Not proposed: " + skipped.joined(separator: "; ") + ".") }
            return lines.isEmpty ? "Nothing to snapshot." : lines.joined(separator: " ")
        }
    }

    /// Why the button cannot run for `binding`, or nil when it can: the project needs a linked hub note in its own
    /// folder under `01-projects/`.
    static func hubPath(for binding: LuunaProjectBinding, associations: [ProjectAssociation]) -> Result<String, Refusal>
    {
        guard let hub = associations.first(where: { $0.luuna == binding })?.hubPath else {
            return .failure(Refusal("Link a project note first (Notes & context), so the snapshot has a folder."))
        }
        guard LuunaSnapshotMarkdown.path(for: .board, hubPath: hub) != nil else {
            return .failure(Refusal("The linked note \(hub) is not in its own folder under 01-projects/."))
        }
        return .success(hub)
    }

    struct Refusal: Error, Equatable {
        let message: String
        init(_ message: String) { self.message = message }
    }

    /// The project a snapshot is for: its binding, its display name and its linked hub note.
    struct Target: Equatable {
        let binding: LuunaProjectBinding
        let name: String
        let hubPath: String
    }

    /// Propose one snapshot per view that was read for the target's project.
    static func propose(
        _ target: Target, work: LuunaWorkStore, knowledge: LuunaKnowledgeStore, changes: VaultChanges
    ) -> Report {
        let (binding, name, hubPath) = (target.binding, target.name, target.hubPath)
        var report = Report()
        let run = AgentRunContext(origin: VaultChanges.snapshotOrigin, conversationID: nil)
        let origin = String(describing: binding.origin)
        func header(_ date: Date?) -> LuunaSnapshotMarkdown.Header {
            LuunaSnapshotMarkdown.Header(id: binding.projectID, name: name, origin: origin, observedAt: date ?? Date())
        }
        let workMatches = work.observedProjectBinding == binding
        let knowledgeMatches = knowledge.observedProjectBinding == binding
        var texts: [(LuunaSnapshotMarkdown.View, String)] = []
        func take<Value>(
            _ view: LuunaSnapshotMarkdown.View, _ observation: LuunaObservation<Value>, matches: Bool,
            render: (Value, LuunaSnapshotMarkdown.Header) -> String
        ) {
            if let reason = skipReason(observation, matches: matches, origin: binding.origin) {
                report.skipped.append("\(view.title) (\(reason))")
            } else if let value = observation.value {
                texts.append((view, render(value, header(observation.lastSuccessAt))))
            }
        }
        take(.board, work.board, matches: workMatches) { LuunaSnapshotMarkdown.board($0, project: $1) }
        take(.expertise, knowledge.memory, matches: knowledgeMatches) {
            LuunaSnapshotMarkdown.expertise($0, project: $1)
        }
        take(.prompts, knowledge.prompts, matches: knowledgeMatches) {
            LuunaSnapshotMarkdown.prompts($0, project: $1)
        }
        let proposals = knowledge.proposals.state.isSuccess ? knowledge.proposals.value : nil
        take(.roots, knowledge.intent, matches: knowledgeMatches) {
            LuunaSnapshotMarkdown.roots($0, proposals: proposals, project: $1)
        }
        for (view, text) in texts {
            guard let path = LuunaSnapshotMarkdown.path(for: view, hubPath: hubPath) else { continue }
            do {
                let outcome = try changes.propose(
                    .snapshot(path: path, text: text), summary: "Luuna \(view.title) snapshot of \(binding.projectID)",
                    run: run, createsFolder: LuunaSnapshotMarkdown.folder)
                report.proposed.append(outcome.path)
            } catch {
                report.skipped.append(
                    "\(view.title) (\((error as? ToolFailure)?.message ?? VaultChanges.describe(error)))")
            }
        }
        return report
    }

    /// Why an observation is not snapshotted: another project, or no successful read in this session. An
    /// uninitialized component is skipped too, so it never becomes an empty list.
    static func skipReason<Value>(
        _ observation: LuunaObservation<Value>, matches: Bool, origin: LuunaOrigin
    ) -> String? {
        guard matches else { return "read for another project" }
        switch observation.state {
        case .populated, .empty: return observation.value == nil ? "not read" : nil
        case .uninitialized: return "not set up in Luuna"
        default: return "not read: " + LuunaStatusWords.describe(observation.state, origin: origin).text
        }
    }
}
