import DailyCore
import Foundation

extension QuickPanelDaily {
    /// Visible Markdown notes directly in `00-inbox/`, newest first. Subfolders (generated automation, reMarkable
    /// imports) and anything the vault read policy excludes are left out.
    nonisolated static func inboxEntries(root: URL, now: Date, limit: Int = 60) -> [Entry] {
        let folder = root.appendingPathComponent(inboxFolder, isDirectory: true)
        let keys: [URLResourceKey] = [.isRegularFileKey, .contentModificationDateKey]
        guard
            let urls = try? FileManager.default.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])
        else { return [] }
        let notes: [(Entry, Date)] = urls.compactMap { url in
            let relative = "\(inboxFolder)/\(url.lastPathComponent)"
            guard url.pathExtension.lowercased() == "md",
                let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true,
                let allowed = try? VaultReadPolicy.resolve(relative, root: root, scope: .standard),
                allowed.path == relative
            else { return nil }
            let modified = values.contentModificationDate ?? .distantPast
            let age = RelativeDateTimeFormatter().localizedString(for: modified, relativeTo: now)
            let name = url.deletingPathExtension().lastPathComponent.replacingOccurrences(of: "-", with: " ")
            let entry = Entry(id: relative, title: name, detail: "\(relative) · \(age)", kind: .inbox, exists: true)
            return (entry, modified)
        }
        return notes.sorted { $0.1 > $1.1 }.prefix(limit).map(\.0)
    }

    // MARK: Formatting

    /// A file name from the user's own title: lowercase words joined by hyphens.
    nonisolated static func slug(_ title: String) -> String? {
        var slug = ""
        for scalar in title.lowercased().unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar) && scalar.isASCII {
                slug.unicodeScalars.append(scalar)
            } else if !slug.isEmpty && !slug.hasSuffix("-") {
                slug += "-"
            }
        }
        while slug.hasSuffix("-") { slug.removeLast() }
        let trimmed = String(slug.prefix(80))
        return trimmed.contains(where: \.isLetter) ? trimmed.trimmingCharacters(in: ["-"]) : nil
    }

    /// The same shape as the vault's existing capture notes: type/tags front matter, a Captures entry and a
    /// back-link to the day.
    nonisolated static func fleetingNote(title: String, body: String, dailyPath: String?, now: Date) -> String {
        let stamp = ISO8601DateFormatter.string(
            from: now, timeZone: .current, formatOptions: [.withInternetDateTime])
        var text = "---\ntype: note\ntags:\n  - capture\n---\n\n# \(title)\n\n## Captures\n\n"
        text += "- \(stamp) · Captured in Daily Workspace.\n"
        if !body.isEmpty { text += "\n\(body)\n" }
        if let dailyPath {
            let link = dailyPath.hasSuffix(".md") ? String(dailyPath.dropLast(3)) : dailyPath
            text += "\nDaily: [[\(link)]]\n"
        }
        return text
    }

    /// `## ` headings of a note, in order, without the hashes.
    nonisolated static func sections(in text: String) -> [String] {
        var seen = Set<String>()
        return text.components(separatedBy: .newlines).compactMap { line in
            guard line.hasPrefix("## ") else { return nil }
            let name = line.dropFirst(3).trimmingCharacters(in: .whitespaces)
            return !name.isEmpty && seen.insert(name).inserted ? name : nil
        }
    }

    /// A Markdown list item; later lines are indented so they stay inside it.
    nonisolated static func listItem(_ text: String) -> String {
        let lines = text.components(separatedBy: .newlines)
        return (["- " + (lines.first ?? "")] + lines.dropFirst().map { "  " + $0 }).joined(separator: "\n")
    }

    /// `text` with `item` added under `## heading`: after the section's last non-blank line, or as the first
    /// paragraph of an empty section. "End of note" appends. Nil when the heading is gone.
    nonisolated static func inserting(_ item: String, under heading: String, in text: String) -> String? {
        let newline = text.contains("\r\n") ? "\r\n" : "\n"
        if heading == endOfNote { return NoteVault.appending(item + newline, to: text) }
        var lines = text.components(separatedBy: newline)
        guard let start = lines.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "## \(heading)" })
        else { return nil }
        var end = start + 1
        while end < lines.count, !lines[end].hasPrefix("# "), !lines[end].hasPrefix("## ") { end += 1 }
        let itemLines = item.components(separatedBy: "\n")
        if let last = (start + 1..<end).last(where: { !lines[$0].trimmingCharacters(in: .whitespaces).isEmpty }) {
            lines.insert(contentsOf: itemLines, at: last + 1)
        } else {
            let closing = end < lines.count || text.hasSuffix(newline) ? [""] : []
            lines.replaceSubrange(start + 1..<end, with: [""] + itemLines + closing)
        }
        return lines.joined(separator: newline)
    }
}
