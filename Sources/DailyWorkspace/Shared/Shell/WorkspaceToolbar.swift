import SwiftUI

// The main window's native unified toolbar, left to right:
//
//   [sidebar toggle] [title / subtitle]      [Go to… ⌘K]      [screen actions…]  [Ask AI] [Capture]
//
// The shell owns the sidebar toggle (system), the Go to… field and the trailing Ask AI and Capture items; the
// screen owns its title (`screenTitle`) and its own actions (`screenToolbar`).
//
// Order: SwiftUI lists toolbar items declared on an outer view before those declared inside it, whatever their
// placement, so a screen's own `.toolbar` would land after the shell's items. `screenToolbar` therefore declares
// the screen's actions and then the shell's trailing items in one toolbar, and tells the shell (a preference)
// not to add its own copy. Screens without actions declare nothing and the shell adds Ask AI and Capture itself.

extension View {
    /// The screen's own toolbar actions, after the Go to… field and before Ask AI and Capture.
    ///
    /// Use plain `Button`, `Toggle`, `Menu` or segmented `Picker` views with a `Label` (title and SF Symbol) and a
    /// `.help` naming the action and its shortcut. Give them no button style: the toolbar draws them, and macOS
    /// shows the symbol with the title as tooltip and accessibility label. Keep the enabled/disabled rules the
    /// controls had in the page; hide an action that cannot apply (a source that is not connected) rather than
    /// leaving it disabled. No accent or primary styling in the toolbar. Call it once per screen, on the screen's
    /// outermost view, and never use a bare `.toolbar` for screen actions (they would land after Capture).
    func screenToolbar<Items: View>(@ViewBuilder _ items: () -> Items) -> some View {
        modifier(ScreenToolbarModifier(items: items()))
    }

    /// The window title for this screen, and an optional subtitle under it. The title is the screen's name, or
    /// the thing it shows (the open note, the selected project). A subtitle only where it carries information
    /// (a count, the selected model); never a description of the screen. An empty subtitle shows none; the
    /// modifier is always applied so the screen keeps its identity when the subtitle appears or goes.
    func screenTitle(_ title: String, subtitle: String? = nil) -> some View {
        navigationTitle(title).navigationSubtitle(subtitle ?? "")
    }
}

/// Set by `screenToolbar`: the screen's toolbar already ends with the shell's Ask AI and Capture items.
struct ScreenDeclaresShellItemsKey: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

private struct ScreenToolbarModifier<Items: View>: ViewModifier {
    let items: Items
    @EnvironmentObject private var navigation: AppNavigation
    @EnvironmentObject private var preferences: Preferences

    func body(content: Content) -> some View {
        content
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) { items }
                ShellTrailingItems(navigation: navigation, preferences: preferences, separated: true)
            }
            .preference(key: ScreenDeclaresShellItemsKey.self, value: true)
    }
}

/// Ask AI (toggles the AI inspector; hidden over Settings) and Capture, always the last toolbar items. With
/// `separated`, macOS 26 and later draw them as their own group, apart from the screen's actions.
struct ShellTrailingItems: ToolbarContent {
    @ObservedObject var navigation: AppNavigation
    @ObservedObject var preferences: Preferences
    var separated = false

    var body: some ToolbarContent {
        if separated {
            if #available(macOS 26, *) {
                ToolbarSpacer(.fixed, placement: .primaryAction)
            }
        }
        ToolbarItemGroup(placement: .primaryAction) {
            if !navigation.showingSettings {
                Toggle(isOn: inspectorShown) {
                    Label("Ask AI", systemImage: "sparkles")
                }
                .help(help("Show or hide the AI sidebar", id: "assistant.panel"))
                .accessibilityLabel(navigation.showingAssistantPanel ? "Hide AI Sidebar" : "Show AI Sidebar")
            }
            Button {
                navigation.showQuickCapture = true
            } label: {
                Label("Capture", systemImage: AppCommand.quickCapture.symbol)
            }
            .help(help("Quick Capture", id: AppCommand.quickCapture.id))
        }
    }

    private var inspectorShown: Binding<Bool> {
        Binding {
            navigation.showingAssistantPanel && !navigation.showingSettings
        } set: { shown in
            navigation.showingAssistantPanel = shown
        }
    }

    private func help(_ title: String, id: String) -> String {
        guard let binding = KeyboardShortcutCatalog.binding(for: id, preferences: preferences) else { return title }
        return "\(title) (\(KeyboardShortcutCatalog.label(for: binding)))"
    }
}

/// The toolbar's search-shaped "Go to…" control: it opens the command palette (screens, actions and note
/// search) and shows its shortcut. While a two-key Go chord waits for its second key, it says so instead.
struct GoToField: View {
    let keys: String
    var pendingHint: String?
    var width = Metrics.goToFieldWidth
    let action: () -> Void

    var body: some View {
        // No `Spacer` in a toolbar item: macOS drops an item whose content has one. The shortcut sits in an
        // overlay at the trailing edge instead.
        Button(action: action) {
            HStack(spacing: Space.s1Half) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text(pendingHint ?? "Go to…")
                    .foregroundStyle(pendingHint == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(Theme.accentText))
                    .lineLimit(1)
            }
            .padding(.leading, Space.s2)
            .padding(.trailing, Space.s8)
            .frame(width: width, height: Metrics.controlMd, alignment: .leading)
            .overlay(alignment: .trailing) {
                if !keys.isEmpty {
                    Text(keys)
                        .foregroundStyle(.tertiary)
                        .padding(.trailing, Space.s2)
                        .accessibilityHidden(true)
                }
            }
            .font(TextRole.body.font)
            .background { GoToFieldGround() }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(keys.isEmpty ? "Go to a screen or run a command" : "Go to a screen or run a command (\(keys))")
        .accessibilityLabel(pendingHint == nil ? "Go to a screen or run a command" : "Awaiting the next navigation key")
    }
}

/// Before macOS 26 a toolbar draws no ground behind a custom item, so the field draws a search field's own.
/// From macOS 26 the toolbar's glass is the field.
private struct GoToFieldGround: View {
    var body: some View {
        if #available(macOS 26, *) {
            Color.clear
        } else {
            RoundedRectangle(cornerRadius: Radius.md, style: .continuous).fill(Theme.fill)
        }
    }
}
