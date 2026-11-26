import SwiftUI

/// The main window's sidebar column, published to the menu bar so View › Show/Hide Sidebar (⌃⌘S by default,
/// rebindable as `sidebar.toggle`) works from anywhere in the window, text views included. The visibility stays
/// window-local: the window owns it and only lends the toggle to the menu while it is the key scene.
struct SidebarToggleAction {
    let isVisible: Bool
    let toggle: () -> Void

    func callAsFunction() { toggle() }
}

private struct SidebarToggleKey: FocusedValueKey {
    typealias Value = SidebarToggleAction
}

extension FocusedValues {
    var sidebarToggle: SidebarToggleAction? {
        get { self[SidebarToggleKey.self] }
        set { self[SidebarToggleKey.self] = newValue }
    }
}

/// How the sidebar makes room for the inspector in a window too narrow for three columns, without overriding the
/// person: the open inspector hides the sidebar (as a Mac window does when it gets too narrow) and brings it back
/// when it closes or the window widens. A sidebar the person hid stays hidden; a sidebar the person showed while
/// the inspector was open stays shown until the inspector closes.
struct SidebarFitting: Equatable {
    /// The sidebar was hidden to make room for the inspector, and comes back when the inspector closes.
    private(set) var yielded = false
    /// The person showed the sidebar while the inspector was open: no more hiding until the inspector closes.
    private(set) var kept = false

    /// The column visibility to change to now, or nil to leave the columns as they are.
    /// - Parameter narrow: the window is narrower than `Metrics.threeColumnWidth`.
    mutating func fit(
        _ visibility: NavigationSplitViewVisibility, inspector: Bool, narrow: Bool
    ) -> NavigationSplitViewVisibility? {
        if !inspector { kept = false }
        if inspector, narrow, !kept, visibility != .detailOnly {
            yielded = true
            return .detailOnly
        }
        if yielded, !inspector || !narrow {
            yielded = false
            return visibility == .detailOnly ? .all : nil
        }
        return nil
    }

    /// The person showed or hid the sidebar (its toolbar toggle, View › Show Sidebar or ⌃⌘S).
    mutating func personChose(_ visibility: NavigationSplitViewVisibility, inspector: Bool) {
        yielded = false
        kept = inspector && visibility != .detailOnly
    }
}
