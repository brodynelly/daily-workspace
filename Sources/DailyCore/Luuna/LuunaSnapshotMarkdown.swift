import Foundation

/// The Markdown of a "Snapshot to vault": one read-only view of a Luuna project (approved 2026-12-05) saved as
/// `01-projects/<hub folder>/luuna/<view>.md`. Each file starts with front matter that marks it generated
/// (`generated: daily-workspace`) and names the source project and when the runtime was read. Statuses, states,
/// kinds and scopes are the runtime's own words, verbatim. There are no checkboxes: a snapshot is context, never
/// tasks, and every bracket in runtime text is escaped so nothing becomes a checkbox or a link.
public enum LuunaSnapshotMarkdown {
    public enum View: String, CaseIterable, Sendable {
        case board, expertise, prompts, roots

        public var title: String {
            switch self {
            case .board: return "Board"
            case .expertise: return "Expertise"
            case .prompts: return "Prompts"
            case .roots: return "Roots"
            }
        }

        /// The read the snapshot copies, as the app runs it.
        public func source(projectID: String) -> String {
            switch self {
            case .board: return "lu board --project \(projectID) --json"
            case .expertise: return "lu memory \(projectID) --json"
            case .prompts: return "lu prompts \(projectID) --json"
            case .roots: return "lu intent-show \(projectID) --json, lu intent-proposals \(projectID) --json"
            }
        }
    }

    /// The marker line every snapshot's front matter carries.
    public static let marker = "generated: daily-workspace"
    /// The folder, inside the project hub's folder, that snapshots go in.
    public static let folder = "luuna"

    /// `01-projects/<hub folder>/luuna/<view>.md` for the hub note at `hubPath`, or nil when the hub is not in its
    /// own folder under `01-projects/`.
    public static func path(for view: View, hubPath: String) -> String? {
        let parts = hubPath.split(separator: "/").map(String.init)
        guard parts.count >= 3, parts[0] == "01-projects", parts.allSatisfy({ !$0.hasPrefix(".") && $0 != ".." })
        else { return nil }
        return (parts.dropLast() + [folder, view.rawValue + ".md"]).joined(separator: "/")
    }

    /// Whether `text` is a snapshot this app generated: its front matter carries `marker`. Only such a note is
    /// replaced by a new snapshot.
    public static func isSnapshot(_ text: String) -> Bool {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").split(
            separator: "\n", omittingEmptySubsequences: false)
        guard lines.first == "---", let end = lines.dropFirst().firstIndex(of: "---") else { return false }
        return lines[1..<end].contains { $0 == marker }
    }

    // MARK: Views

    public static func board(_ board: LuunaBoard, project: Header) -> String {
        var body: [String] = []
        for lane in board.columns {
            body.append("## " + inline(lane.column.title))
            body.append("")
            let cards = lane.cards.filter { $0.projectID == project.id }
            if cards.isEmpty { body.append("No cards.") }
            for card in cards {
                var parts = [inline(card.title), "kind: " + inline(card.kind.rawValue)]
                if let ticket = card.ticketID { parts.append("ticket " + inline(ticket)) }
                if let run = card.runID { parts.append("run " + inline(run)) }
                if let state = card.state { parts.append("state: " + inline(state.rawValue)) }
                body.append("- " + parts.joined(separator: " · "))
            }
            body.append("")
        }
        if board.columns.isEmpty { body += ["The board has no columns.", ""] }
        if let note = board.note, !note.isEmpty { body += ["Luuna’s note: " + inline(note), ""] }
        return document(.board, project: project, body: body)
    }

    public static func expertise(_ records: [LuunaMemoryRecord], project: Header) -> String {
        var body: [String] = []
        for record in records {
            var parts = [inline(record.content), "scope: " + inline(record.scope.rawValue)]
            parts.append("provenance: " + inline(record.provenance))
            parts.append("id " + inline(record.id))
            body.append("- " + parts.joined(separator: " · "))
        }
        if records.isEmpty { body.append("No memory records.") }
        return document(.expertise, project: project, body: body + [""])
    }

    public static func prompts(_ records: [LuunaPromptRecord], project: Header) -> String {
        var body = records.map { record in
            "- "
                + ([inline(record.name), "version \(record.version)"]
                + (record.hash.map { ["hash " + inline($0)] } ?? []))
                .joined(separator: " · ")
        }
        if records.isEmpty { body.append("No prompts.") }
        return document(.prompts, project: project, body: body + [""])
    }

    /// Accepted intent, its relations and the pending proposals. Proposals that were not read are said to be
    /// unread, never "none".
    public static func roots(_ view: LuunaIntentView, proposals: [LuunaIntentProposal]?, project: Header) -> String {
        var body = ["## Accepted intent", ""]
        for node in view.nodes {
            body.append(
                "- "
                    + [
                        inline(node.slug), "kind: " + inline(node.kind.rawValue),
                        "status: " + inline(node.status.rawValue),
                        "by " + inline(node.author),
                    ].joined(separator: " · "))
        }
        if view.nodes.isEmpty { body.append("Nothing accepted yet.") }
        body += ["", "## Relations", ""]
        let slugs = Dictionary(view.nodes.map { ($0.id, $0.slug) }, uniquingKeysWith: { first, _ in first })
        for edge in view.edges {
            let from = inline(slugs[edge.from] ?? edge.from)
            let to = inline(slugs[edge.to] ?? edge.to)
            body.append("- \(from) → \(inline(edge.rel.rawValue)) → \(to)")
        }
        if view.edges.isEmpty { body.append("No relations.") }
        body += ["", "## Pending proposals", ""]
        if let proposals {
            for proposal in proposals {
                var parts = ["kind: " + inline(proposal.kind.rawValue), "status: " + inline(proposal.status.rawValue)]
                if let from = proposal.from, let to = proposal.to {
                    parts.append(inline(from) + " → " + inline(proposal.rel?.rawValue ?? "?") + " → " + inline(to))
                }
                if let reason = proposal.reason { parts.append("reason: " + inline(reason)) }
                parts.append("by " + inline(proposal.by))
                body.append("- " + parts.joined(separator: " · "))
            }
            if proposals.isEmpty { body.append("No pending proposals.") }
        } else {
            body.append("Proposals were not read, so they are not listed.")
        }
        return document(.roots, project: project, body: body + [""])
    }

    // MARK: Document

    /// The source project and when the runtime was read.
    public struct Header: Equatable, Sendable {
        public let id: String
        public let name: String
        public let origin: String
        public let observedAt: Date

        public init(id: String, name: String, origin: String, observedAt: Date) {
            self.id = id
            self.name = name
            self.origin = origin
            self.observedAt = observedAt
        }
    }

    static func document(_ view: View, project: Header, body: [String]) -> String {
        let observed = ISO8601DateFormatter().string(from: project.observedAt)
        let head = [
            "---", marker, "source: luuna", "project: " + quoted(project.id), "origin: " + quoted(project.origin),
            "view: " + view.rawValue, "observed: " + observed, "---", "",
            "# " + inline(project.name) + " · " + view.title, "",
            "A read-only snapshot of `" + view.source(projectID: project.id).replacingOccurrences(of: "`", with: "")
                + "`, read at " + observed
                + ". Luuna owns these records and statuses; this note is not updated when they change.", "",
        ]
        return (head + body).joined(separator: "\n")
    }

    /// A YAML double-quoted scalar (JSON string syntax is valid YAML).
    static func quoted(_ value: String) -> String {
        let encoded = (try? JSONEncoder().encode(value)).flatMap { String(bytes: $0, encoding: .utf8) } ?? "\"\""
        return encoded.replacingOccurrences(of: "\\/", with: "/")
    }

    /// Runtime text on one line, with Markdown that could make a checkbox, a link, an embed, a tag line or HTML
    /// escaped. The words themselves are kept verbatim.
    static func inline(_ text: String) -> String {
        let oneLine = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }.joined(separator: " ")
        var escaped = ""
        for character in oneLine {
            if "\\[]`<>*#".contains(character) { escaped.append("\\") }
            escaped.append(character)
        }
        return escaped
    }
}
