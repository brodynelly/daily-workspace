import SwiftUI

/// One step of a breadcrumb trail. Ancestors with an action render as accent links; the last crumb is the
/// page itself.
struct Crumb: Identifiable {
    let id = UUID()
    let title: String
    var action: (() -> Void)?

    init(_ title: String, action: (() -> Void)? = nil) {
        self.title = title
        self.action = action
    }
}

/// An in-content title, only where it adds information the window title does not carry (Today's date, the
/// name of the record a detail column shows). The screen's own name is the window title (`screenTitle`), and
/// the screen's actions are toolbar items (`screenToolbar`), so most screens have no `PageHeader`.
/// No description sentence: what a screen is for lives in `AppSection.description` (palette and Help).
/// Optional breadcrumbs sit above the title, an optional meta line under it, and actions trail it only when
/// they act on what this title names (not on the whole screen).
struct PageHeader<Actions: View>: View {
    let title: String
    var meta: String?
    var breadcrumbs: [Crumb] = []
    @ViewBuilder var actions: Actions

    init(title: String, meta: String? = nil, breadcrumbs: [Crumb] = [], @ViewBuilder actions: () -> Actions) {
        self.title = title
        self.meta = meta
        self.breadcrumbs = breadcrumbs
        self.actions = actions()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.sHalf) {
            if !breadcrumbs.isEmpty {
                Breadcrumbs(items: breadcrumbs).padding(.bottom, Space.s1)
            }
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: Space.s4) {
                    heading.fixedSize()
                    Spacer(minLength: 0)
                    HStack(spacing: Space.s2) { actions }.fixedSize()
                }
                VStack(alignment: .leading, spacing: Space.s2) {
                    heading
                    ChipFlow { actions }
                }
            }
            if let meta {
                Text(meta)
                    .textRole(.bodySmall)
                    .foregroundStyle(Theme.inkMuted)
                    .monospacedDigit()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var heading: some View {
        Text(title)
            .textRole(.pageTitle)
            .foregroundStyle(Theme.ink)
            .accessibilityAddTraits(.isHeader)
    }
}

extension PageHeader where Actions == EmptyView {
    init(title: String, meta: String? = nil, breadcrumbs: [Crumb] = []) {
        self.init(title: title, meta: meta, breadcrumbs: breadcrumbs) { EmptyView() }
    }
}

/// Where a nested page sits: ancestors as accent links separated by "/", the current page in ink.
struct Breadcrumbs: View {
    let items: [Crumb]

    var body: some View {
        HStack(spacing: Space.s2) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, crumb in
                if index > 0 { Text(verbatim: "/").foregroundStyle(Theme.inkMuted).accessibilityHidden(true) }
                if index == items.count - 1 || crumb.action == nil {
                    Text(crumb.title).foregroundStyle(index == items.count - 1 ? Theme.ink : Theme.inkBody)
                } else if let action = crumb.action {
                    Button(crumb.title, action: action).buttonStyle(.plain).foregroundStyle(Theme.accentText)
                }
            }
        }
        .textRole(.bodySmall, lineBox: false)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Breadcrumb")
    }
}

/// The content column of one screen, inside the detail column: the page padding, then the blocks 24 pt apart.
///
/// - `regular` (the default): a centred column up to `Metrics.contentMaxWidth`. Dashboards and forms (Today,
///   Open Loops, Settings).
/// - `fill`: the whole width. List/detail screens and grids (Projects, Notes, Calendar).
/// - `reading`: a centred readable measure (`Metrics.readingWidth`). Prose and conversations.
///
/// `scrolls: false` is for screens that manage their own scrolling (the editor, the Assistant): the column then
/// fills the height and its content decides what scrolls.
struct Page<Content: View>: View {
    enum Width { case regular, fill, reading }

    var width: Width = .regular
    var scrolls = true
    @ViewBuilder var content: Content

    init(width: Width = .regular, scrolls: Bool = true, @ViewBuilder content: () -> Content) {
        self.width = width
        self.scrolls = scrolls
        self.content = content()
    }

    var body: some View {
        if scrolls {
            ScrollView { column }
        } else {
            // Both height bounds: the column takes exactly the height offered, so its content (an editor, a
            // transcript) is laid out to fit instead of reporting its whole length.
            column.frame(minHeight: 0, maxHeight: .infinity, alignment: .top)
        }
    }

    /// Both width bounds are always given, so the column is never wider than offered (content that reports a
    /// larger width, such as an editor, is laid out to the column instead of pushing it off-centre).
    private var column: some View {
        VStack(alignment: .leading, spacing: Space.s6) { content }
            .frame(
                minWidth: 0, maxWidth: maxWidth, minHeight: scrolls ? nil : 0, maxHeight: scrolls ? nil : .infinity,
                alignment: .topLeading
            )
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .top)
            .padding(Metrics.pagePadding)
    }

    private var maxWidth: CGFloat {
        switch width {
        case .regular: return Metrics.contentMaxWidth
        case .fill: return .infinity
        case .reading: return Metrics.readingWidth
        }
    }
}
