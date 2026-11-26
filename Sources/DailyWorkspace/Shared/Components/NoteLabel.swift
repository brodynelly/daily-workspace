import SwiftUI

/// How a vault-relative note path is shown: title first, folder dimmed, so `a/index.md` and
/// `b/index.md` stay distinguishable everywhere.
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

/// A note in a list: its title in ink, then its folder muted (shortened from the front when the row is narrow).
/// The whole path is the tooltip and the accessibility value.
struct NoteLabel: View {
    let path: String
    var icon: String?

    var body: some View {
        Group {
            if let icon {
                Label {
                    names
                } icon: {
                    Image(systemName: icon).foregroundStyle(Theme.inkMuted)
                }
            } else {
                names
            }
        }
        .help(path)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: NotePath.title(path)))
        .accessibilityValue(Text(verbatim: path))
    }

    private var names: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.s1Half) {
            Text(verbatim: NotePath.title(path))
                .foregroundStyle(Theme.ink)
                .lineLimit(1)
                .layoutPriority(1)
            if let folder = NotePath.folder(path) {
                Text(verbatim: folder)
                    .textRole(.bodySmall, lineBox: false)
                    .foregroundStyle(Theme.inkMuted)
                    .lineLimit(1)
                    .truncationMode(.head)
            }
        }
    }
}
