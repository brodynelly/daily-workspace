import Foundation

/// Listings over the vault's file metadata (paths, sizes, modification dates) for the Assistant's `list_notes` and
/// `resurface_notes`. Works on a scoped traversal, so excluded paths never appear, and never reads note text.
/// Ages are whole days from the file system, never from model text, so "when did I last touch this" is a fact.
public enum VaultCatalog {
    public enum Sort: String, CaseIterable, Sendable {
        /// Most recently changed first.
        case recent
        /// Least recently changed first (what has been waiting longest).
        case oldest
        /// By path.
        case name
    }

    /// One note in a listing.
    public struct Entry: Codable, Equatable, Sendable {
        public let path: String
        public let title: String
        /// When the file last changed, if the file system says.
        public let modified: Date?
        /// Whole days since `modified`.
        public let ageDays: Int?
        public let bytes: Int?
    }

    /// A folder directly inside the listed one, with how many notes are under it.
    public struct Folder: Codable, Equatable, Sendable {
        public let path: String
        public let notes: Int
    }

    public struct Listing: Codable, Equatable, Sendable {
        /// The folder listed, or nil for the whole vault.
        public let folder: String?
        public let notes: [Entry]
        public let folders: [Folder]
        /// Notes that matched before `limit`.
        public let total: Int
        public let truncated: Bool
        /// True when part of the vault could not be listed, so notes may be missing.
        public var incomplete = false
    }

    /// What to list: a folder (the whole vault when nil), the order, an age filter and a count.
    public struct Query: Equatable, Sendable {
        public var folder: String?
        public var sort: Sort
        public var modifiedWithinDays: Int?
        public var limit: Int

        public init(folder: String? = nil, sort: Sort = .recent, modifiedWithinDays: Int? = nil, limit: Int = 20) {
            self.folder = folder
            self.sort = sort
            self.modifiedWithinDays = modifiedWithinDays
            self.limit = limit
        }
    }

    /// The notes in `files` matching `query`, sorted, at most `query.limit`, plus the folder's direct subfolders.
    public static func list(_ files: [VaultFile], _ query: Query, now: Date) -> Listing {
        let sort = query.sort
        let limit = query.limit
        let modifiedWithinDays = query.modifiedWithinDays
        let prefix = query.folder.map(normalizedFolder) ?? ""
        let inside = files.filter { prefix.isEmpty || $0.path.hasPrefix(prefix + "/") }
        var counts: [String: Int] = [:]
        for file in inside {
            let rest = prefix.isEmpty ? file.path : String(file.path.dropFirst(prefix.count + 1))
            guard let slash = rest.firstIndex(of: "/") else { continue }
            let child = String(rest[..<slash])
            counts[prefix.isEmpty ? child : prefix + "/" + child, default: 0] += 1
        }
        let recent = inside.filter { file in
            guard let days = modifiedWithinDays else { return true }
            guard let age = ageDays(file.modified, now: now) else { return false }
            return age <= days
        }
        let sorted = recent.sorted { lhs, rhs in
            switch sort {
            case .name:
                return lhs.path.localizedStandardCompare(rhs.path) == .orderedAscending
            case .recent, .oldest:
                let left = lhs.modified ?? .distantPast
                let right = rhs.modified ?? .distantPast
                if left == right { return lhs.path < rhs.path }
                return sort == .recent ? left > right : left < right
            }
        }
        let kept = sorted.prefix(max(limit, 0)).map { entry($0, now: now) }
        let folders = counts.map { Folder(path: $0.key, notes: $0.value) }
            .sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        return Listing(
            folder: prefix.isEmpty ? nil : prefix, notes: kept, folders: folders, total: sorted.count,
            truncated: sorted.count > kept.count)
    }

    /// Up to `limit` of `files` untouched for at least `minAgeDays`, in a stable order for `seed` (for example the
    /// day), so the same day resurfaces the same notes and the next day different ones.
    public static func resurfacing(
        _ files: [VaultFile], minAgeDays: Int, limit: Int, now: Date, seed: String
    ) -> [Entry] {
        let old = files.filter { file in
            guard let age = ageDays(file.modified, now: now) else { return false }
            return age >= minAgeDays
        }.sorted { $0.path < $1.path }
        var shuffle = StableShuffle(seed: seed)
        return shuffle.shuffled(old).prefix(max(limit, 0)).map { entry($0, now: now) }
    }

    /// Whole days from `modified` to `now`, never negative.
    public static func ageDays(_ modified: Date?, now: Date) -> Int? {
        guard let modified else { return nil }
        return max(0, Int(now.timeIntervalSince(modified) / 86_400))
    }

    /// `folder` without leading, trailing or doubled slashes.
    public static func normalizedFolder(_ folder: String) -> String {
        folder.split(separator: "/").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            .joined(separator: "/")
    }

    public static func entry(_ file: VaultFile, now: Date) -> Entry {
        Entry(
            path: file.path, title: URL(fileURLWithPath: file.path).deletingPathExtension().lastPathComponent,
            modified: file.modified, ageDays: ageDays(file.modified, now: now), bytes: file.size)
    }
}
