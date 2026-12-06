import DailyCore
import Foundation

/// The vault navigation tools over the selected vault: the daily note at its settings path, folder listings by
/// file metadata, backlinks and resurfacing. All read through the exclusion policy and never write.
extension WorkspaceAssistantContext {
    func dailyNote(day: LocalDay, maxBytes: Int) async throws -> ToolDailyNote {
        let root = try requireVault()
        let path: String
        do {
            path = try dailyNotePath(day)
        } catch let failure as ToolFailure {
            throw failure
        } catch {
            throw ToolFailure("The daily note's location could not be resolved: \(error.localizedDescription)")
        }
        let scope = scope
        return try await Task.detached(priority: .userInitiated) {
            let allowed = try VaultReadPolicy.resolve(path, root: root, scope: scope)
            guard FileManager.default.fileExists(atPath: allowed.url.path) else {
                // A note is "missing" only when the vault itself can be inspected; otherwise it is unknown.
                guard Self.canList(root) else {
                    throw ToolFailure("The vault can't be read right now, so the daily note is unknown, not missing.")
                }
                return ToolDailyNote(
                    day: day.description, path: allowed.path, exists: false, text: nil, truncated: false)
            }
            let note = try Self.read(allowed, maxBytes: maxBytes)
            return ToolDailyNote(
                day: day.description, path: note.path, exists: true, text: note.text, truncated: note.truncated)
        }.value
    }

    func listNotes(_ query: VaultCatalog.Query, now: Date) async throws -> VaultCatalog.Listing {
        let root = try requireVault()
        let scope = scope
        let folder = query.folder.map(VaultCatalog.normalizedFolder).flatMap { $0.isEmpty ? nil : $0 }
        if let folder {
            guard !folder.split(separator: "/").contains(where: { $0 == ".." || $0 == "." }) else {
                throw ToolFailure("\(folder) is outside the vault, so it was not listed.")
            }
            // The path rules, then symlinks and nested repositories on the way to the folder and in the folder itself
            // (a placeholder child makes `fileSystemExclusion` check every component of `folder` as a folder).
            if let exclusion = scope.exclusion(forPath: folder, isDirectory: true)
                ?? VaultReadPolicy.fileSystemExclusion(folder + "/.probe", root: root)
            {
                throw ToolFailure(
                    "\(folder) is excluded from what the Assistant may read (\(VaultReadPolicy.describe(exclusion))).")
            }
            var isFolder: ObjCBool = false
            let url = root.appendingPathComponent(folder)
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder), isFolder.boolValue else {
                throw ToolFailure(
                    "There is no folder \(folder). Call list_notes without a folder to see the top level.")
            }
        }
        return try await Task.detached(priority: .userInitiated) {
            let traversal = scope.traverse(root: root, subpath: folder ?? "")
            if traversal.files.isEmpty, !traversal.isComplete {
                throw ToolFailure("The vault could not be listed right now, so its notes are unknown, not empty.")
            }
            var listing = VaultCatalog.list(traversal.files, query, now: now)
            listing.incomplete = !traversal.isComplete
            return listing
        }.value
    }

    func backlinks(path: String, limit: Int) async throws -> ToolBacklinks {
        let root = try requireVault()
        let allowed = try VaultReadPolicy.resolve(path, root: root, scope: scope)
        let index = await scopedIndex(root: root)
        if index.notes.isEmpty, index.skippedUnreadable > 0 {
            throw ToolFailure("The vault could not be read right now, so its backlinks are unknown, not empty.")
        }
        let notes = index.notes
        let hits = await Task.detached(priority: .userInitiated) {
            let title = URL(fileURLWithPath: allowed.path).deletingPathExtension().lastPathComponent
            return VaultIndex.backlinks(to: allowed.path, in: notes).prefix(max(limit, 0)).map { note in
                ToolNoteHit(path: note.path, title: note.title, snippet: NoteSearch.snippet(note.text, terms: [title]))
            }
        }.value
        return ToolBacklinks(notes: hits, incomplete: !index.isComplete)
    }

    func resurface(query: String?, minAgeDays: Int, limit: Int, now: Date, seed: String) async throws
        -> ToolResurfacing
    {
        let root = try requireVault()
        let scope = scope
        let index = await scopedIndex(root: root)
        let notes = index.notes
        return try await Task.detached(priority: .userInitiated) {
            let traversal = scope.traverse(root: root)
            if traversal.files.isEmpty, !traversal.isComplete {
                throw ToolFailure("The vault could not be listed right now, so there is nothing known to resurface.")
            }
            var files = traversal.files
            if let query {
                let matched = Set(VaultIndex.search(query, in: notes).map(\.path))
                files = files.filter { matched.contains($0.path) }
            }
            let texts = Dictionary(notes.map { ($0.path, $0.text) }, uniquingKeysWith: { first, _ in first })
            let picked = VaultCatalog.resurfacing(files, minAgeDays: minAgeDays, limit: limit, now: now, seed: seed)
            return ToolResurfacing(
                notes: picked.map {
                    ToolResurfacedNote(
                        path: $0.path, title: $0.title, ageDays: $0.ageDays,
                        snippet: NoteSearch.snippet(Self.withoutFrontMatter(texts[$0.path] ?? ""), terms: []))
                },
                // Notes listed but not readable may have matched the query or lost their snippet.
                incomplete: !traversal.isComplete || !index.isComplete)
        }.value
    }

    /// `text` after a leading YAML front matter block, so a snippet starts with what Brody wrote.
    nonisolated static func withoutFrontMatter(_ text: String) -> String {
        let lines = text.components(separatedBy: "\n")
        guard lines.first?.trimmingCharacters(in: .whitespaces) == "---",
            let end = lines.dropFirst().firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" })
        else { return text }
        return lines[(end + 1)...].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// True when `root` is an existing directory whose entries can be listed.
    nonisolated static func canList(_ root: URL) -> Bool {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: root.path, isDirectory: &isDirectory), isDirectory.boolValue
        else { return false }
        return (try? FileManager.default.contentsOfDirectory(atPath: root.path)) != nil
    }
}
