import Foundation

/// What the Sentinel asks the model, and how its JSON answers are read. The model judges; it never decides what a
/// person sees about a record (titles, statuses, paths and dates come from the candidates).
public enum SentinelPrompts {
    /// Longest `why` or `next_step` kept from the model.
    public static let maxAdviceCharacters = 240
    /// The detector id of findings the daily hunt adds. Their titles are the model's words and are shown as such.
    public static let huntDetector = "hunt.model"
    /// Most findings one daily hunt may add.
    public static let maxHuntFindings = 5

    /// The triage question for `candidates`, numbered `c1`, `c2`, … in order.
    public static func triage(_ candidates: [SentinelCandidate], at time: String) -> String {
        let lines = candidates.enumerated().map { offset, candidate in
            let evidence = candidate.evidence.map { "\($0.kind.rawValue)=\($0.id)" }.joined(separator: ", ")
            return "- c\(offset + 1) [\(candidate.detector), \(candidate.severity.rawValue)] \(candidate.title) "
                + "(\(evidence))"
        }
        return """
            Sentinel check at \(time), running in the background while Brody is away. You are his manager's \
            hole-hunter: be skeptical and eager to find what will actually bite him, but stay silent about what \
            can wait. Deterministic checks found the candidates below. Use the read tools to verify any you are \
            unsure of (open the note, check the ticket or the agenda). You cannot change anything.

            For each candidate decide: keep (it needs Brody's attention soon) or drop (noise, already handled, \
            or harmless). Severity is low, medium or high. Never treat an old checkbox as a task, and never read \
            a completed run as a closed ticket.

            Candidates:
            \(lines.joined(separator: "\n"))

            Answer with only a JSON array, one object per candidate, no prose:
            [{"id":"c1","keep":true,"severity":"medium","why":"one sentence","next_step":"one short action"}]
            """
    }

    /// Read the model's triage answer. Unknown ids, malformed objects and anything outside the array are ignored, so
    /// a partial answer still judges what it can. Keys of the result are candidate fingerprints.
    public static func parseTriage(
        _ answer: String, candidates: [SentinelCandidate], model: String
    ) -> [String: SentinelTriage] {
        guard let items = jsonArray(in: answer) else { return [:] }
        var result: [String: SentinelTriage] = [:]
        for item in items {
            guard
                let id = item["id"] as? String, id.hasPrefix("c"), let number = Int(id.dropFirst()),
                number >= 1, number <= candidates.count, let keep = item["keep"] as? Bool
            else { continue }
            let candidate = candidates[number - 1]
            let severity = (item["severity"] as? String).flatMap(SentinelSeverity.init(rawValue:)) ?? candidate.severity
            result[candidate.fingerprint] = SentinelTriage(
                keep: keep, severity: severity, why: clip(item["why"]), nextStep: clip(item["next_step"]),
                model: model)
        }
        return result
    }

    /// The daily deep hunt: look for holes the detectors cannot see. `known` are titles already open, so the model
    /// does not repeat them.
    public static func hunt(known: [String], at time: String) -> String {
        let open = known.isEmpty ? "(none)" : known.prefix(40).map { "- \($0)" }.joined(separator: "\n")
        return """
            Daily Sentinel hunt at \(time), running while Brody is away. Act as his skeptical chief of staff: \
            look across today's and tomorrow's agenda, his recent daily notes, open loops and Luuna projects for \
            holes that will bite him: a commitment with no follow-up, a deadline with no preparation, a project \
            drifting with nobody on it, a meeting that conflicts with stated priorities. Use the read tools; you \
            cannot change anything. Never treat an old checkbox as a task.

            Already reported (do not repeat):
            \(open)

            Report at most \(maxHuntFindings) new holes, only ones you verified with a tool in this run. Each must \
            cite the exact note path or record id a tool returned. Answer with only a JSON array, no prose \
            ([] when nothing new matters):
            [{"title":"one line","area":"commitments","severity":"medium","evidence":[{"kind":"notePath",\
            "id":"01-projects/x.md"}],"why":"one sentence","next_step":"one short action"}]
            """
    }

    /// Hunt findings whose every evidence id is one a tool returned in that run (`citedIDs`). Others are dropped:
    /// a model cannot cite what it did not read.
    public static func parseHunt(
        _ answer: String, citedIDs: Set<String>, model: String
    ) -> [(SentinelCandidate, SentinelTriage)] {
        guard let items = jsonArray(in: answer) else { return [] }
        var result: [(SentinelCandidate, SentinelTriage)] = []
        for item in items {
            guard result.count < maxHuntFindings else { break }
            guard
                let title = item["title"] as? String, !title.trimmingCharacters(in: .whitespaces).isEmpty,
                let raw = item["evidence"] as? [[String: Any]]
            else { continue }
            let evidence = raw.compactMap { entry -> SentinelEvidence? in
                guard
                    let kind = (entry["kind"] as? String).flatMap(SentinelEvidence.Kind.init(rawValue:)),
                    let id = entry["id"] as? String, citedIDs.contains(id)
                else { return nil }
                return SentinelEvidence(kind: kind, id: id)
            }
            guard !evidence.isEmpty, evidence.count == raw.count else { continue }
            let area = (item["area"] as? String).flatMap(SentinelArea.init(rawValue:)) ?? .commitments
            let severity = (item["severity"] as? String).flatMap(SentinelSeverity.init(rawValue:)) ?? .medium
            let candidate = SentinelCandidate(
                detector: huntDetector, area: area, title: String(title.prefix(maxAdviceCharacters)),
                evidence: evidence, severity: severity, stateKey: "hunt")
            let triage = SentinelTriage(
                keep: true, severity: severity, why: clip(item["why"]), nextStep: clip(item["next_step"]),
                model: model)
            result.append((candidate, triage))
        }
        return result
    }

    private static func clip(_ value: Any?) -> String {
        let text = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return String(text.prefix(maxAdviceCharacters))
    }

    /// The first top-level JSON array in `text` (models sometimes wrap it in a code fence or a sentence).
    static func jsonArray(in text: String) -> [[String: Any]]? {
        guard let start = text.firstIndex(of: "["), let end = text.lastIndex(of: "]"), start < end else { return nil }
        let data = Data(text[start...end].utf8)
        return (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]]
    }
}
