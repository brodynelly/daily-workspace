import SwiftUI

enum SettingsTab: String, CaseIterable, Hashable {
    case vault, editor, keyboard, ai, luuna, permissions

    var title: String {
        switch self {
        case .vault: return "Vault"
        case .editor: return "Editor"
        case .keyboard: return "Keyboard"
        case .ai: return "AI"
        case .luuna: return "Luuna"
        case .permissions: return "Permissions"
        }
    }

    var symbol: String {
        switch self {
        case .vault: return "folder"
        case .editor: return "cursorarrow.motionlines"
        case .keyboard: return "keyboard"
        case .ai: return "bubble.left"
        case .luuna: return "point.3.connected.trianglepath.dotted"
        case .permissions: return "hand.raised"
        }
    }
}

/// Settings as a floating dialog over the current screen (owner decision 2026-12-05): the title and Done on top,
/// the tabs as one segmented control under it, then the tab's grouped `Form`. Done, Esc or ⌘. close it, and the
/// screen behind it is never replaced.
struct SettingsView: View {
    @EnvironmentObject private var navigation: AppNavigation
    var body: some View {
        VStack(spacing: 0) {
            header
            // Where the six tabs do not fit, the same choice is a pop-up menu.
            ViewThatFits(in: .horizontal) {
                PillTabs(options: SettingsTab.allCases, selection: $navigation.settingsTab, title: \.title)
                tabPicker.pickerStyle(.menu).fixedSize()
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, Space.s5)
            .padding(.bottom, Space.s3)
            Hairline()
            page
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(
            minWidth: Metrics.sheetComparisonWidth, idealWidth: Metrics.settingsDialogWidth,
            minHeight: Metrics.sheetComparisonWidth * 3 / 4, idealHeight: Metrics.settingsDialogHeight
        )
        .background(Theme.surface)
        .background(SheetAllowsQuit())
        .tint(Theme.accent)
    }

    private var header: some View {
        HStack(spacing: Space.s3) {
            Text("Settings")
                .textRole(.sectionTitle, lineBox: false)
                .foregroundStyle(Theme.ink)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: Space.s2)
            Button("Done") { navigation.closeSettings() }
                .buttonStyle(.soft)
                .keyboardShortcut(.cancelAction)
                .help("Close Settings (Esc)")
        }
        .padding(.horizontal, Space.s5)
        .padding(.top, Space.s4)
        .padding(.bottom, Space.s4)
    }

    private var tabPicker: some View {
        Picker("Settings section", selection: $navigation.settingsTab) {
            ForEach(SettingsTab.allCases, id: \.self) { tab in
                Text(tab.title).tag(tab)
            }
        }
        .labelsHidden()
    }

    @ViewBuilder private var page: some View {
        switch navigation.settingsTab {
        case .vault: VaultSettingsView()
        case .editor: EditorSettingsView()
        case .keyboard: KeyboardShortcutsSettingsView()
        case .ai: AISettingsView()
        case .luuna: LuunaSettingsView()
        case .permissions: PermissionsSettingsView()
        }
    }
}

/// One Settings tab: a native grouped `Form`. Its sections sit in a centred column of `columnWidth`, while the
/// form's scroll view keeps the whole detail column, so the scroller stays at the window edge.
struct SettingsForm<Content: View>: View {
    @ViewBuilder var content: Content

    init(@ViewBuilder content: () -> Content) { self.content = content() }

    /// The sections' width, as in System Settings.
    static var columnWidth: CGFloat { 680 }

    /// The extra side margin that centres a `columnWidth` column in `width`; zero once the column is narrower.
    static func sideMargin(for width: CGFloat) -> CGFloat {
        max(0, ((width - columnWidth) / 2).rounded(.down))
    }

    var body: some View {
        GeometryReader { geometry in
            Form { content }
                .formStyle(.grouped)
                .scrollContentBackground(.hidden)
                .contentMargins(.horizontal, Self.sideMargin(for: geometry.size.width), for: .scrollContent)
        }
        .background(Theme.surface)
    }
}

/// A setting whose value is a path or another identity: the title, then the value whole under it (it wraps,
/// never truncates, and can be selected), with optional actions trailing. The value is also the tooltip and the
/// accessibility value.
struct SettingsPathRow<Actions: View>: View {
    let title: String
    let value: String
    var monospaced = true
    @ViewBuilder var actions: Actions

    init(_ title: String, value: String, monospaced: Bool = true, @ViewBuilder actions: () -> Actions) {
        self.title = title
        self.value = value
        self.monospaced = monospaced
        self.actions = actions()
    }

    var body: some View {
        LabeledContent {
            HStack(spacing: Space.s2) { actions }.fixedSize()
        } label: {
            Text(title)
            Text(verbatim: value)
                .font(monospaced ? TextRole.mono.font : TextRole.bodySmall.font)
                .foregroundStyle(Theme.inkMuted)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .help(value)
        }
        .accessibilityElement(children: .contain)
        .accessibilityValue(Text(verbatim: value))
    }
}

extension SettingsPathRow where Actions == EmptyView {
    init(_ title: String, value: String, monospaced: Bool = true) {
        self.init(title, value: value, monospaced: monospaced) { EmptyView() }
    }
}

extension Text {
    /// A form row's explanation, the second text of its label: muted, under the title.
    func settingsSubtitle() -> Text { foregroundStyle(Theme.inkMuted) }

    /// A field label's title and explanation keep the form's own fonts when the field's text is set in mono.
    func settingsFieldTitle() -> Text { font(TextRole.body.font) }
    func settingsFieldSubtitle() -> Text { font(TextRole.bodySmall.font).foregroundStyle(Theme.inkMuted) }
}

/// A note inside a settings section, as a row of its own: muted, wrapping, never a box.
struct SettingsNote: View {
    let text: String
    var systemImage: String?

    init(_ text: String, systemImage: String? = nil) {
        self.text = text
        self.systemImage = systemImage
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.s2) {
            if let systemImage {
                Image(systemName: systemImage).accessibilityHidden(true)
            }
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(Theme.inkMuted)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
