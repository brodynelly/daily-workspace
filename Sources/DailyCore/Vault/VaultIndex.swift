import Foundation

public struct IndexedNote: Identifiable, Equatable, Sendable {
    public var id: String { path }
    public let path: String
    public let text: String
    public var title: String { URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent }
}

/// Search and backlinks over notes read by `VaultIndex.scan(root:scope:)`, which applies the exclusion policy
/// before reading any content.
public enum VaultIndex {
    public static func search(_ query: String, in notes: [IndexedNote]) -> [IndexedNote] {
        let terms = query.split(whereSeparator: \.isWhitespace).map(String.init)
        return notes.filter { note in
            terms.allSatisfy {
                note.path.localizedCaseInsensitiveContains($0) || note.text.localizedCaseInsensitiveContains($0)
            }
        }
    }

    public static func backlinks(to path: String, in notes: [IndexedNote]) -> [IndexedNote] {
        let target = (path as NSString).deletingPathExtension.lowercased()
        let basename = (target as NSString).lastPathComponent
        let pattern = #"\[\[([^\]]+)\]\]|\]\(([^)]+)\)"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        return notes.filter { note in
            guard note.path != path else { return false }
            let text = note.text as NSString
            return regex.matches(in: note.text, range: NSRange(location: 0, length: text.length)).contains { match in
                let wiki = match.range(at: 1).location != NSNotFound
                let raw = text.substring(with: match.range(at: wiki ? 1 : 2))
                let link =
                    raw.components(separatedBy: "|")[0].components(separatedBy: "#")[0].removingPercentEncoding ?? raw
                let normalized = (link as NSString).deletingPathExtension.lowercased()
                if wiki { return normalized == target || normalized == basename }
                let resolved = URL(fileURLWithPath: "/" + note.path).deletingLastPathComponent().appendingPathComponent(
                    link
                ).standardizedFileURL.path
                return (resolved as NSString).deletingPathExtension.lowercased() == "/" + target
            }
        }
    }
}
