import CoreGraphics

/// How the Notes screen divides its width: the note browser beside the editor, and the editor's readable column.
enum NotesLayout {
    /// The note browser column.
    static let browserWidth: CGFloat = 240
    /// Below this page width the browser starts hidden, so a narrow window gives the editor the room; the toolbar's
    /// Note list toggle still shows it.
    static let browserAutoWidth: CGFloat = 640

    /// Whether the browser shows: always while searching (its results live there), else the person's choice, else
    /// whether the page is wide enough. A width of 0 (before the first layout) counts as wide.
    static func showsBrowser(pageWidth: CGFloat, choice: Bool?, searching: Bool) -> Bool {
        if searching { return true }
        if let choice { return choice }
        return pageWidth == 0 || pageWidth >= browserAutoWidth
    }
}

/// The editor's text column: lines at most `lineWidth` long, centred, at least `minimumInset` from either edge.
/// The editor itself (and its scroller) still fills the page.
enum ReadableColumn {
    /// A 720 pt reading column (`Metrics.readingWidth`) less 20 pt of padding on each side.
    static let lineWidth: CGFloat = 680
    static let minimumInset: CGFloat = 24
    /// Space above the first line and below the last.
    static let verticalInset: CGFloat = 24

    /// The text container's horizontal inset for a text view `viewWidth` wide.
    static func horizontalInset(
        viewWidth: CGFloat, lineWidth: CGFloat = lineWidth, minimum: CGFloat = minimumInset
    ) -> CGFloat {
        max(minimum, ((viewWidth - lineWidth) / 2).rounded(.down))
    }
}

/// One row of the note browser. A note can be listed in more than one section (recent and a project), so the
/// row's identity includes its section.
struct NoteBrowserItem: Identifiable, Hashable {
    enum Section: String {
        case today, recent, project, result
    }

    let section: Section
    /// Vault-relative path of the note the row opens.
    let path: String

    var id: String { "\(section.rawValue):\(path)" }

    /// The row to highlight for the open note: the row the person chose while it still shows that note, else the
    /// first row that does (today's note before a recent copy of it), else none.
    static func selection(chosen: String?, openPath: String?, in items: [NoteBrowserItem]) -> String? {
        guard let openPath else { return nil }
        if let chosen, items.contains(where: { $0.id == chosen && $0.path == openPath }) { return chosen }
        return items.first { $0.path == openPath }?.id
    }
}
