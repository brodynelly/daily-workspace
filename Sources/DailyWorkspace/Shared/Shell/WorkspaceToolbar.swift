import SwiftUI

// The main window's native unified toolbar, left to right:
//
//   [sidebar toggle] [Back, over Settings] [title / subtitle]   [Go to… ⌘K]   [screen actions…]  [Ask AI] [Capture]
//
// The shell owns the sidebar toggle (system), Back, the Go to… field and the trailing Ask AI and Capture items; the
// screen owns its title (`screenTitle`) and its own actions (`screenToolbar`).
//
// Order: SwiftUI lists toolbar items declared on an outer view before those declared inside it, whatever their
// placement, so a screen's own `.toolbar` would land after the shell's items. `screenToolbar` therefore declares
// the screen's actions and then the shell's trailing items in one toolbar. Every screen (and Settings) calls it,
// with or without actions, so Ask AI and Capture never move between screens; the shell adds them itself only for
// a screen that forgot (`ScreenDeclaresShellItemsKey`).
//
// Narrow windows (`ToolbarFit`): as the room shrinks, the Go to… field shortens, then becomes an icon, then the
// screen's actions fold into one More menu. Ask AI and Capture always stay, and on macOS 26.1 and later they are
// also the last items the toolbar's own » overflow takes.

extension View {
    /// The screen's own toolbar actions, after the Go to… field and before Ask AI and Capture. Call it exactly
    /// once per screen, on the screen's outermost view, even with no actions (`screenToolbar()`).
    ///
    /// Use plain `Button`, `Toggle`, `Menu`, `ControlGroup` or `SegmentedControl` views with a `Label` (title and
    /// SF Symbol) and a `.help` naming the action and its shortcut. Give them no button style: the toolbar draws
    /// them, and macOS shows the symbol with the title as tooltip and accessibility label. Keep the
    /// enabled/disabled rules the controls had in the page; hide an action that cannot apply (a source that is not
    /// connected) rather than leaving it disabled. No accent or primary styling in the toolbar, and never a
    /// `Spacer` inside an item (macOS drops the whole item). In a narrow window (`ToolbarFit.narrow`) the actions
    /// are shown as items of one More menu, so each must also read well as a menu item. Never use a bare
    /// `.toolbar` for screen actions (they would land after Capture).
    func screenToolbar<Items: View>(@ViewBuilder _ items: () -> Items) -> some View {
        modifier(ScreenToolbarModifier(items: items()))
    }

    /// A screen without toolbar actions: the shell's Ask AI and Capture only.
    func screenToolbar() -> some View {
        modifier(ScreenToolbarModifier(items: EmptyView()))
    }

    /// For a screen that needs other placements than its trailing actions (`.navigation`, `.secondaryAction`, a
    /// `ToolbarSpacer` between its own groups): its toolbar content, then Ask AI and Capture. Nothing folds into a
    /// More menu here: read `@Environment(\.toolbarFit)` and drop or shorten items yourself in a narrow window.
    /// Prefer `screenToolbar { }`; call one of the two, once.
    func screenToolbarContent<Content: ToolbarContent>(@ToolbarContentBuilder _ content: () -> Content) -> some View {
        modifier(ScreenToolbarContentModifier(content: content()))
    }

    /// The window title for this screen, and an optional subtitle under it. The title is the screen's name, or
    /// the thing it shows (the open note, the selected project). A subtitle only where it carries information
    /// (a count, the selected model); never a description of the screen. An empty subtitle shows none; the
    /// modifier is always applied so the screen keeps its identity when the subtitle appears or goes.
    func screenTitle(_ title: String, subtitle: String? = nil) -> some View {
        navigationTitle(title).navigationSubtitle(subtitle ?? "")
    }
}

/// How much room the window toolbar has for the title and items, from the window width and the sidebar. Things
/// give way in this order as the window narrows: the Go to… field shortens, then becomes an icon, then the
/// screen's actions fold into one More menu. Ask AI and Capture always stay.
enum ToolbarFit: Comparable, Sendable {
    /// The full Go to… field.
    case wide
    /// A shorter Go to… field.
    case regular
    /// Go to… as an icon button.
    case compact
    /// Go to… as an icon button, and the screen's actions in one More menu.
    case narrow

    /// - Parameters:
    ///   - windowWidth: the window content's width; 0 before the first layout (treated as wide).
    ///   - sidebarWidth: the sidebar column's width, or nil while the sidebar is hidden.
    init(windowWidth: CGFloat, sidebarWidth: CGFloat?) {
        guard windowWidth > 0 else {
            self = .wide
            return
        }
        // The toolbar's room right of the sidebar, or right of the traffic lights and the sidebar toggle.
        let room = windowWidth - (sidebarWidth ?? Metrics.toolbarLeadingChrome)
        if room >= Metrics.toolbarWideRoom {
            self = .wide
        } else if room >= Metrics.toolbarRegularRoom {
            self = .regular
        } else if room >= Metrics.toolbarCompactRoom {
            self = .compact
        } else {
            self = .narrow
        }
    }
}

private struct ToolbarFitKey: EnvironmentKey {
    static let defaultValue = ToolbarFit.wide
}

/// Set inside the More menu a narrow toolbar folds the screen's actions into.
private struct InToolbarOverflowKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// The room the window toolbar has (`RootView` sets it for the current screen).
    var toolbarFit: ToolbarFit {
        get { self[ToolbarFitKey.self] }
        set { self[ToolbarFitKey.self] = newValue }
    }

    /// True for views drawn as items of the narrow toolbar's More menu (`SegmentedControl` becomes a picker).
    var inToolbarOverflow: Bool {
        get { self[InToolbarOverflowKey.self] }
        set { self[InToolbarOverflowKey.self] = newValue }
    }
}

/// Set by `screenToolbar`: the screen's toolbar already ends with the shell's Ask AI and Capture items.
struct ScreenDeclaresShellItemsKey: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

private struct ScreenToolbarModifier<Items: View>: ViewModifier {
    let items: Items
    @Environment(\.toolbarFit) private var fit
    @EnvironmentObject private var navigation: AppNavigation
    @EnvironmentObject private var preferences: Preferences

    private var hasItems: Bool { Items.self != EmptyView.self }

    func body(content: Content) -> some View {
        content
            .toolbar {
                if hasItems {
                    if fit == .narrow {
                        ToolbarItem(placement: .primaryAction) {
                            Menu {
                                items.environment(\.inToolbarOverflow, true)
                            } label: {
                                Label("More", systemImage: "ellipsis.circle")
                            }
                            .help("More actions for this screen")
                        }
                    } else {
                        ToolbarItemGroup(placement: .primaryAction) { items }
                    }
                }
                ShellTrailingItems(navigation: navigation, preferences: preferences, separated: hasItems)
            }
            .preference(key: ScreenDeclaresShellItemsKey.self, value: true)
    }
}

private struct ScreenToolbarContentModifier<Items: ToolbarContent>: ViewModifier {
    let content: Items
    @EnvironmentObject private var navigation: AppNavigation
    @EnvironmentObject private var preferences: Preferences

    func body(content view: Content) -> some View {
        view
            .toolbar {
                content
                ShellTrailingItems(navigation: navigation, preferences: preferences, separated: true)
            }
            .preference(key: ScreenDeclaresShellItemsKey.self, value: true)
    }
}

/// Ask AI (toggles the AI inspector; hidden where it does not apply: over Settings and on the Assistant screen)
/// and Capture, always the last toolbar items. With `separated`, macOS 26 and later draw them as their own group,
/// apart from the screen's actions. On macOS 26.1 and later they are the last items the » overflow takes.
struct ShellTrailingItems: ToolbarContent {
    @ObservedObject var navigation: AppNavigation
    @ObservedObject var preferences: Preferences
    var separated = false

    var body: some ToolbarContent {
        #if compiler(>=6.2)
            if separated {
                if #available(macOS 26, *) {
                    ToolbarSpacer(.fixed, placement: .primaryAction)
                }
            }
        #endif
        #if compiler(>=6.4)
            if #available(macOS 26.1, *) {
                items.visibilityPriority(.high)
            } else {
                items
            }
        #else
            items
        #endif
    }

    @ToolbarContentBuilder private var items: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            if navigation.askAIAvailable {
                // The visible name is the VoiceOver and Voice Control name; the toggle itself reports on or off.
                Toggle(isOn: inspectorShown) {
                    Label("Ask AI", systemImage: "sparkles")
                }
                .help(help("Show or hide Ask AI", id: "assistant.panel"))
            }
            Button {
                navigation.showQuickCapture = true
            } label: {
                Label("Capture", systemImage: AppCommand.quickCapture.symbol)
            }
            .help(help("Capture a thought", id: AppCommand.quickCapture.id))
        }
    }

    private var inspectorShown: Binding<Bool> {
        Binding {
            navigation.assistantInspectorShown
        } set: { shown in
            navigation.showingAssistantPanel = shown
        }
    }

    private func help(_ title: String, id: String) -> String {
        guard let binding = KeyboardShortcutCatalog.binding(for: id, preferences: preferences) else { return title }
        return "\(title) (\(KeyboardShortcutCatalog.label(for: binding)))"
    }
}

/// The toolbar's "Go to…" control: it opens the command palette (screens, actions and note search) and shows its
/// shortcut. A search-shaped field while the toolbar has room, an icon button when it does not (`ToolbarFit`).
/// While a two-key Go chord waits for its second key it says so in words, with a keyboard mark and the accent:
/// "Go to: T P O N C A F".
struct GoToField: View {
    let keys: String
    var pendingHint: String?
    var fit = ToolbarFit.wide
    let action: () -> Void

    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            switch fit {
            case .wide: field(width: Metrics.goToFieldWidth)
            case .regular: field(width: Metrics.goToFieldCompactWidth)
            case .compact, .narrow: iconButton
            }
        }
        .help(keys.isEmpty ? "Go to a screen or run a command" : "Go to a screen or run a command (\(keys))")
        .accessibilityLabel(pendingHint == nil ? "Go to a screen or run a command" : "Waiting for the next key")
        .accessibilityValue(pendingHint ?? "")
    }

    private var symbol: String { pendingHint == nil ? "magnifyingglass" : "keyboard" }

    private var tint: Color {
        pendingHint == nil ? (hovered ? Theme.inkBody : Theme.inkMuted) : Theme.accentText
    }

    private func field(width: CGFloat) -> some View {
        // No `Spacer` in a toolbar item: macOS drops an item whose content has one. The shortcut sits in an
        // overlay at the trailing edge instead.
        Button(action: action) {
            HStack(spacing: Space.s1Half) {
                Image(systemName: symbol)
                    .iconRole(.inline)
                    .foregroundStyle(tint)
                    .accessibilityHidden(true)
                Text(pendingHint ?? "Go to…")
                    .foregroundStyle(tint)
                    .lineLimit(1)
            }
            .padding(.leading, Space.s2Half)
            .padding(.trailing, pendingHint == nil ? Space.s8 : Space.s2Half)
            .frame(width: width, height: Metrics.controlMd, alignment: .leading)
            .overlay(alignment: .trailing) {
                if pendingHint == nil, !keys.isEmpty {
                    Text(keys)
                        .textRole(.monoCaption, lineBox: false)
                        .foregroundStyle(Theme.inkSubdued)
                        .padding(.trailing, Space.s2Half)
                        .accessibilityHidden(true)
                }
            }
            .font(TextRole.body.font)
            .background { GoToFieldGround(hovered: hovered) }
            .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .animation(Motion.stateChange(reduceMotion: reduceMotion), value: hovered)
    }

    /// No room for a field: a toolbar button, with the waiting keys beside it while a chord waits.
    @ViewBuilder private var iconButton: some View {
        if let pendingHint {
            Button(action: action) {
                Label(pendingHint, systemImage: symbol)
                    .foregroundStyle(Theme.accentText)
            }
            .labelStyle(.titleAndIcon)
        } else {
            Button(action: action) {
                Label("Go to…", systemImage: symbol)
            }
        }
    }
}

/// The Go to… field's clean pill on every macOS: the raised fill inside a subtle hairline border
/// (on macOS 26 the toolbar's glass around it is hidden, `RootView.goToItem`).
private struct GoToFieldGround: View {
    var hovered = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let edgeColor: Color =
            if hovered {
                colorScheme == .dark ? Theme.border : Theme.borderStrong
            } else {
                colorScheme == .dark ? Theme.edge : Theme.border
            }
        Capsule(style: .continuous)
            .fill(hovered ? Theme.fill : Theme.surfaceRaised)
            .overlay(Capsule(style: .continuous).strokeBorder(edgeColor, lineWidth: Metrics.borderWidth))
    }
}
