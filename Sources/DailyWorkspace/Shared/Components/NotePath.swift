import Foundation

/// The parts of a vault-relative note path a list shows: its title, then its folder, so `a/index.md` and
/// `b/index.md` stay distinguishable. The whole path stays in the row's tooltip and accessibility value.
enum NotePath {
    static func title(_ path: String) -> String {
        URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
    }

    /// Containing folder, or nil at the vault root.
    static func folder(_ path: String) -> String? {
        let folder = (path as NSString).deletingLastPathComponent
        return folder.isEmpty ? nil : folder
    }

    /// Single-line form for menus: "index — projects/alpha".
    static func menuTitle(_ path: String) -> String {
        folder(path).map { "\(title(path)) — \($0)" } ?? title(path)
    }
}
