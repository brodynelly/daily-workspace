import CoreGraphics

/// How the Notes screen divides its width: the note browser beside the editor, and the editor's readable column.
enum NotesLayout {
    /// The note browser column.
    static let browserWidth: CGFloat = 240
    /// Below this page width the browser starts hidden, so a narrow window gives the editor the room; the toolbar's
    /// Note list toggle still shows it.
    static let browserAutoWidth: CGFloat = 640
    /// The least each of the editor and the preview should keep while both show beside the browser.
    static let paneMinWidth: CGFloat = 360
    /// The browser's automatic threshold while the preview shares the width: room for the list and two readable
    /// panes (960 pt).
    static let browserAutoWidthWithPreview: CGFloat = browserWidth + 2 * paneMinWidth

    static func showsSplitPreview(pageWidth: CGFloat, browserShown: Bool) -> Bool {
        pageWidth == 0 || pageWidth - (browserShown ? browserWidth : 0) >= 2 * paneMinWidth
    }

    /// Whether the browser shows: always while searching (its results live there), else the person's choice, else
    /// whether the page is wide enough for it and the editor (and the preview, while it shows). A width of 0
    /// (before the first layout) counts as wide.
    static func showsBrowser(pageWidth: CGFloat, choice: Bool?, searching: Bool, previewShown: Bool = false) -> Bool {
        if searching { return true }
        if let choice { return choice }
        return pageWidth == 0 || pageWidth >= (previewShown ? browserAutoWidthWithPreview : browserAutoWidth)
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

    /// How the person reached the row.
    enum Gesture {
        /// A click (or another pointer or accessibility selection): a choice.
        case select
        /// The arrow keys or type-select moving through the list: browsing, not a choice.
        case browse
        /// Return, a double-click or the Open menu item: the explicit choice.
        case primary
    }

    /// What reaching the row does. Browsing only highlights, so passing over notes never opens them (opening
    /// records a note as recent, which would reorder Recent under the selection and rewrite settings.json). A
    /// click opens the note, but never creates today's note: only the explicit primary action (or the row's
    /// Create button) does, as "Open today's note" always has.
    func action(_ gesture: Gesture, todayExists: Bool) -> NoteBrowserAction {
        switch gesture {
        case .browse:
            return .highlight
        case .select:
            guard section == .today else { return .open(path: path) }
            return todayExists ? .openToday(create: false) : .highlight
        case .primary:
            return section == .today ? .openToday(create: true) : .open(path: path)
        }
    }
}

/// What the note browser does for a row (`NoteBrowserItem.action`).
enum NoteBrowserAction: Equatable {
    /// Move the highlight to the row; nothing opens.
    case highlight
    /// Open the note at a vault-relative path (read-only: a missing note is reported, never created).
    case open(path: String)
    /// Open today's note; only `create: true` may write it, from the daily template.
    case openToday(create: Bool)

    /// Carries the action out through the model, as every other way of opening a note does.
    @MainActor func perform(on model: AppModel) {
        switch self {
        case .highlight: break
        case .open(let path): model.openNote(path)
        case .openToday(let create): model.openToday(create: create)
        }
    }
}
