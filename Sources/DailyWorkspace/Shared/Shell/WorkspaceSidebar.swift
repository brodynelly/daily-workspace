import SwiftUI

/// What the sidebar can select: one of the seven screens, or Settings (which stays inside the main window).
enum SidebarItem: Hashable {
    case section(AppSection)
    case settings
}

extension AppNavigation {
    /// The sidebar's selection: Settings while it is open, otherwise the current screen. Choosing a screen
    /// leaves Settings, even when that screen is already the current one.
    var sidebarSelection: SidebarItem {
        get { showingSettings ? .settings : .section(section) }
        set {
            switch newValue {
            case .settings: showSettings()
            case .section(let section): self.section = section
            }
        }
    }
}

/// The main window's sidebar: the seven screens in a native source list (system material, selection, keyboard
/// navigation, the system toggle), then Settings pinned at the bottom with the vault status line under it.
/// A badge appears only where its count is meaningful and exact.
struct WorkspaceSidebar: View {
    @EnvironmentObject private var navigation: AppNavigation
    @EnvironmentObject private var preferences: Preferences
    @EnvironmentObject private var vaultSession: VaultSession
    @EnvironmentObject private var openLoops: OpenLoopsStore
    /// The person's sidebar icon size (System Settings › Appearance), which sets the rows' height.
    @Environment(\.sidebarRowSize) private var rowSize

    var body: some View {
        List(selection: selection) {
            ForEach(AppSection.allCases) { section in
                Label(section.title, systemImage: section.symbol)
                    .badge(badge(for: section))
                    .tag(SidebarItem.section(section))
                    .help(help(section.title, command: .go(section)))
                    .accessibilityHint(section.description)
            }
        }
        .listStyle(.sidebar)
        .accessibilityLabel("Screens")
        .safeAreaInset(edge: .bottom, spacing: 0) { footer }
    }

    /// Settings and the vault line, pinned under the screens. They are their own source list so Settings keeps
    /// the native row and selection (both lists share the selection), and the vault line is a row too, so its mark
    /// and words line up with the icons and titles above. The list is as tall as its two rows at the person's
    /// sidebar icon size. (Settings is also ⌘, from anywhere; Tab moves between the two lists.)
    private var footer: some View {
        List(selection: selection) {
            Label("Settings", systemImage: AppCommand.settings.symbol)
                .tag(SidebarItem.settings)
                .help(help("Settings", command: .settings))
            StatusLine(
                tone: vaultSession.state.statusTone, label: vaultSession.state.statusLabel,
                detail: vaultSession.state.statusDetail
            )
            .selectionDisabled()
        }
        .listStyle(.sidebar)
        .scrollDisabled(true)
        .scrollContentBackground(.hidden)
        .frame(height: Self.footerHeight(rowSize))
        .accessibilityLabel("Settings and vault")
    }

    /// The footer list's height: two sidebar rows at the person's icon size, then a little room under the vault
    /// line. The rows are macOS 26's heights (measured: small about 25, medium 32, large 40), the tallest so far,
    /// so they never clip on earlier versions.
    static func footerHeight(_ size: SidebarRowSize) -> CGFloat {
        let row: CGFloat
        switch size {
        case .small: row = 26
        case .large: row = 40
        default: row = 32
        }
        return 2 * row + Space.s2
    }

    private var selection: Binding<SidebarItem?> {
        Binding {
            navigation.sidebarSelection
        } set: { item in
            // A click on empty space deselects; the window always shows a screen, so that is ignored.
            if let item { navigation.sidebarSelection = item }
        }
    }

    private func badge(for section: AppSection) -> Int {
        guard section == .openLoops else { return 0 }
        return openLoops.needsYouCount ?? 0
    }

    private func help(_ title: String, command: AppCommand) -> String {
        let keys = command.configuredLabel(using: preferences)
        return keys.isEmpty ? title : "\(title) (\(keys))"
    }
}

/// One live state in words, led by its tone's mark in the icon column (the sidebar footer's vault line, a row of
/// the footer list so it lines up with the rows above). Nothing pulses.
struct StatusLine: View {
    let tone: Tone
    let label: String
    var detail: String?

    var body: some View {
        Label {
            Text(label).textRole(.caption, lineBox: false).foregroundStyle(Theme.inkMuted).lineLimit(1)
        } icon: {
            ToneMark(tone: tone)
        }
        .help(detail ?? label)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(detail ?? "")
    }
}
