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
