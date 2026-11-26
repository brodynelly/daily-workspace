import SwiftUI

/// What the sidebar can select: one of the six screens, or Settings (which stays inside the main window).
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

/// The main window's sidebar: the six screens in a native source list (system material, selection, keyboard
/// navigation, the system toggle), then Settings pinned at the bottom with the vault status line under it.
/// A badge appears only where its count is meaningful and exact.
struct WorkspaceSidebar: View {
    @EnvironmentObject private var navigation: AppNavigation
    @EnvironmentObject private var preferences: Preferences
    @EnvironmentObject private var vaultSession: VaultSession
    @EnvironmentObject private var openLoops: OpenLoopsStore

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

    /// Settings and the vault line, pinned under the screens. Settings is its own one-row source list so it
    /// keeps the native row and selection; both lists share the selection.
    private var footer: some View {
        VStack(alignment: .leading, spacing: 0) {
            List(selection: selection) {
                Label("Settings", systemImage: AppCommand.settings.symbol)
                    .tag(SidebarItem.settings)
                    .help(help("Settings", command: .settings))
            }
            .listStyle(.sidebar)
            .scrollDisabled(true)
            .scrollContentBackground(.hidden)
            .frame(height: Self.settingsListHeight)
            StatusLine(
                tone: vaultSession.state.statusTone, label: vaultSession.state.statusLabel,
                detail: vaultSession.state.statusDetail
            )
            .padding(.horizontal, Space.s5)
            .padding(.top, Space.s1)
            .padding(.bottom, Space.s3)
        }
    }

    /// One sidebar row plus the list's own insets.
    private static let settingsListHeight: CGFloat = 44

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

/// One live state in words, led by its tone's mark (the sidebar footer's vault line). Nothing pulses.
struct StatusLine: View {
    let tone: Tone
    let label: String
    var detail: String?

    var body: some View {
        HStack(spacing: Space.s2) {
            ToneMark(tone: tone)
            Text(label).textRole(.caption, lineBox: false).foregroundStyle(.secondary).lineLimit(1)
        }
        .help(detail ?? label)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(detail ?? "")
    }
}
