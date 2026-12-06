import Foundation

/// Whether a daily note's daily section holds anything yet, for `SentinelSnapshot.DailyNote.dailySectionEmpty`.
public enum SentinelDailySection {
    /// True when the `## heading` section has no non-blank line before the next `#` or `##` heading. Without that
    /// heading, true when the note has nothing besides front matter and `#` title lines.
    public static func isEmpty(_ text: String, heading: String) -> Bool {
        let lines = text.components(separatedBy: .newlines)
        let target = "## \(heading)"
        if let start = lines.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == target }) {
            for line in lines[(start + 1)...] {
                if line.hasPrefix("# ") || line.hasPrefix("## ") { break }
                if !line.trimmingCharacters(in: .whitespaces).isEmpty { return false }
            }
            return true
        }
        return bodyLines(lines).allSatisfy { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            return trimmed.isEmpty || trimmed == "#" || trimmed.hasPrefix("# ")
        }
    }

    /// `lines` without a leading `---` front matter block.
    private static func bodyLines(_ lines: [String]) -> ArraySlice<String> {
        guard lines.first == "---", let end = lines.dropFirst().firstIndex(of: "---") else { return lines[...] }
        return lines[(end + 1)...]
    }
}
