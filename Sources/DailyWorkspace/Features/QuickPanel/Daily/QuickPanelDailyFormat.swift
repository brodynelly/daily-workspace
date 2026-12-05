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

    /// A new fleeting note's starting text, in the shape of the vault's capture notes: type/tags front matter, the
    /// `# title` heading, a Captures entry and a back-link to the day, then an empty line to write on. While the note
    /// is new, `retitled` keeps the heading in step with the popup's title field.
    nonisolated static func fleetingNote(title: String, dailyPath: String?, now: Date) -> String {
        let stamp = ISO8601DateFormatter.string(
            from: now, timeZone: .current, formatOptions: [.withInternetDateTime])
        var text = "---\ntype: note\ntags:\n  - capture\n---\n\n\(heading(title))\n\n## Captures\n\n"
        text += "- \(stamp) · Captured in Daily Workspace.\n"
        if let dailyPath {
            let link = dailyPath.hasSuffix(".md") ? String(dailyPath.dropLast(3)) : dailyPath
            text += "\nDaily: [[\(link)]]\n"
        }
        return text + "\n"
    }

    /// The `# ` heading line for a title, kept on one line.
    nonisolated static func heading(_ title: String) -> String {
        "# " + title.components(separatedBy: .newlines).joined(separator: " ").trimmingCharacters(in: .whitespaces)
    }

    /// `text` with its title heading (the first line after any front matter that starts with `# `) changed from
    /// `previous` to `title`, only while that line still reads exactly `heading(previous)`: a heading the user edited
    /// by hand is left alone. Nil when nothing changes. Only that line's characters change; line endings stay.
    nonisolated static func retitled(_ text: String, from previous: String, to title: String) -> String? {
        let old = heading(previous)
        let new = heading(title)
        guard old != new else { return nil }
        let note = text as NSString
        var index = 0
        var inFrontMatter = false
        var found: NSRange?
        let whole = NSRange(location: 0, length: note.length)
        note.enumerateSubstrings(in: whole, options: .byLines) { line, range, _, stop in
            guard let line else { return }
            defer { index += 1 }
            if index == 0 && line == "---" {
                inFrontMatter = true
            } else if inFrontMatter {
                if line == "---" { inFrontMatter = false }
            } else if line.hasPrefix("# ") || line == "#" {
                if line == old { found = range }
                stop.pointee = true
            }
        }
        guard let found else { return nil }
        return note.replacingCharacters(in: found, with: new)
    }

    /// Where the cursor starts in a daily note: the UTF-16 offset at the end of the last non-blank line under
    /// `## heading` (the heading line itself when the section is empty), or the end of the note without that
    /// heading. A section ends at the next `#` or `##` heading.
    nonisolated static func cursor(afterSection heading: String, in text: String) -> Int {
        let note = text as NSString
        var inSection = false
        var end: Int?
        let whole = NSRange(location: 0, length: note.length)
        note.enumerateSubstrings(in: whole, options: .byLines) { line, range, _, stop in
            guard let line else { return }
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if inSection {
                if line.hasPrefix("# ") || line.hasPrefix("## ") {
                    stop.pointee = true
                } else if !trimmed.isEmpty {
                    end = NSMaxRange(range)
                }
            } else if trimmed == "## \(heading)" {
                inSection = true
                end = NSMaxRange(range)
            }
        }
        return end ?? note.length
    }
}
