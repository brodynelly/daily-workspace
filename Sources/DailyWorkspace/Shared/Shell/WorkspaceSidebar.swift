import SwiftUI

/// What the sidebar can select: one of the nine screens, or Settings (which stays inside the main window).
enum SidebarItem: Hashable {
    case section(AppSection)
    case settings
    /// Opens Help › Debug Log in its own window; never a selection.
    case debugLog
}

extension AppNavigation {
    /// The sidebar's selection: Settings while it is open, otherwise the current screen. Choosing a screen
    /// leaves Settings, even when that screen is already the current one.
    var sidebarSelection: SidebarItem {
        get { showingSettings ? .settings : .section(section) }
        set {
            switch newValue {
            case .settings: showSettings()
            case .debugLog: break
            case .section(let section): self.section = section
            }
        }
    }
}

extension SidebarItem {
    var title: String {
        switch self {
        case .section(let section): return section.title
        case .settings: return "Settings"
        case .debugLog: return "Debug log"
        }
    }

    var symbol: String {
        switch self {
        case .section(let section): return section.symbol
        case .settings: return AppCommand.settings.symbol
        case .debugLog: return "ladybug"
        }
    }

    /// The row's tile and the glyph on it: the screen's colour, or a plain card for Settings.
    var tile: Color {
        switch self {
        case .section(let section): return section.tileToken.color
        case .settings, .debugLog: return Theme.surfaceRaised
        }
    }

    var glyph: Color {
        switch self {
        case .section(let section): return section.tileGlyphToken.color
        case .settings, .debugLog: return Theme.ink
        }
    }

    /// The command whose shortcut the row's tooltip shows.
    var command: AppCommand {
        switch self {
        case .section(let section): return .go(section)
        case .settings, .debugLog: return .settings
        }
    }
}

extension AppSection {
    /// The screen's colour: its sidebar tile.
    var tileToken: ColorToken {
        switch self {
        case .today: return .tileToday
        case .projects: return .tileProjects
        case .openLoops: return .tileOpenLoops
        case .notes: return .tileNotes
        case .calendar: return .tileCalendar
        case .assistant: return .tileAssistant
        case .feed: return .tileFeed
        case .mail: return .tileMail
        case .reminders: return .tileReminders
        }
    }

    /// The glyph on the tile: ink, or white on the Projects blue.
    var tileGlyphToken: ColorToken { self == .projects ? .inkOnAccent : .inkOnHighlight }
}

/// The main window's sidebar, the Playground rail: the app's mark, the nine screens in `AppSection` order (so
/// ⌘1…⌘9 match what you see), each led by its coloured tile, then Settings and the vault capsule pinned at the
/// bottom. The current screen is a card on the rail (outline, hard shadow, its tile tipped). Up and Down move
/// between screens while the rail has keyboard focus, like a source list. A badge appears only where its count
/// is meaningful and exact.
struct WorkspaceSidebar: View {
    @EnvironmentObject private var navigation: AppNavigation
    @EnvironmentObject private var preferences: Preferences
    @EnvironmentObject private var vaultSession: VaultSession
    @EnvironmentObject private var openLoops: OpenLoopsStore
    @Environment(\.openWindow) private var openWindow
    @FocusState private var focused: Bool

    /// Every row, top to bottom: the screens, then Settings.
    static let items: [SidebarItem] = AppSection.allCases.map { .section($0) } + [.settings]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.s4) {
                    if preferences.showSidebarBrand { SidebarBrand() }
                    VStack(alignment: .leading, spacing: Space.s1) {
                        ForEach(AppSection.allCases) { section in
                            row(.section(section), count: badge(for: section))
                                .accessibilityHint(section.description)
                        }
                    }
                }
                .padding(.horizontal, Space.s3)
                .padding(.top, Space.s2)
                .padding(.bottom, Space.s4)
            }
            .scrollIndicators(.automatic)
            footer
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.sidebar.ignoresSafeArea())
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onMoveCommand(perform: move)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Screens")
    }

    /// Settings, the Debug Log and the vault capsule, pinned under the screens. (Settings is also ⌘, and the
    /// Debug Log ⌥⌘L, from anywhere.)
    private var footer: some View {
        VStack(alignment: .leading, spacing: Space.s2Half) {
            VStack(alignment: .leading, spacing: Space.s1) {
                row(.settings)
                SidebarRow(item: .debugLog, count: 0, selected: false, focused: false) {
                    openWindow(id: WindowID.debugLog)
                }
                .help("Debug Log (⌥⌘L)")
            }
            StatusLine(
                tone: vaultSession.state.statusTone, label: vaultSession.state.statusLabel,
                detail: vaultSession.state.statusDetail)
        }
        .padding(.horizontal, Space.s3)
        .padding(.bottom, Space.s3)
    }

    private func row(_ item: SidebarItem, count: Int = 0) -> some View {
        SidebarRow(item: item, count: count, selected: navigation.sidebarSelection == item, focused: focused) {
            navigation.sidebarSelection = item
        }
        .help(help(item.title, command: item.command))
    }

    private func move(_ direction: MoveCommandDirection) {
        guard let index = Self.items.firstIndex(of: navigation.sidebarSelection) else { return }
        switch direction {
        case .up where index > 0: navigation.sidebarSelection = Self.items[index - 1]
        case .down where index < Self.items.count - 1: navigation.sidebarSelection = Self.items[index + 1]
        default: break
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

/// The app's mark and name at the head of the rail. Decorative: the window title names the screen.
private struct SidebarBrand: View {
    var body: some View {
        HStack(spacing: Space.s2Half) {
            SidebarTile(symbol: "sparkles", fill: Theme.highlight, glyph: Theme.inkOnHighlight, tilted: true)
            Text("Daily Workspace")
                .textRole(.wordmark, lineBox: false)
                .foregroundStyle(Theme.ink)
                .lineLimit(1)
        }
        .padding(.horizontal, Space.s1Half)
        .accessibilityHidden(true)
    }
}

/// One rail row: the tile, the title and an optional count. The current row is a card with a 3 pt hard shadow,
/// lifted a point; a hovered row takes the page ground inside an outline.
private struct SidebarRow: View {
    let item: SidebarItem
    let count: Int
    let selected: Bool
    let focused: Bool
    let action: () -> Void

    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            HStack(spacing: Space.s2Half) {
                SidebarTile(symbol: item.symbol, fill: item.tile, glyph: item.glyph, tilted: selected)
                Text(item.title)
                    .textRole(.label, lineBox: false)
                    .foregroundStyle(selected ? Theme.ink : Theme.inkBody)
                    .lineLimit(1)
                Spacer(minLength: Space.s1)
                if count >= 1 {
                    Text(verbatim: "\(count)")
                        .textRole(.overline, lineBox: false)
                        .monospacedDigit()
                        .foregroundStyle(Theme.surface)
                        .padding(.horizontal, Space.s1Half)
                        .frame(minWidth: Metrics.badgeHeight, minHeight: StatusBadge.height)
                        .background(Capsule().fill(Theme.ink))
                        .accessibilityLabel("\(count) need you")
                }
            }
            .padding(.leading, Space.s1Half)
            .padding(.trailing, Space.s2)
            .frame(maxWidth: .infinity, minHeight: Metrics.sidebarRowHeight, alignment: .leading)
            .background { background }
            .overlay {
                if selected && focused {
                    RoundedRectangle(cornerRadius: Radius.md + Space.s1Half / 2, style: .continuous)
                        .strokeBorder(Theme.focusRing, lineWidth: Metrics.edgeWidth)
                        .padding(-Space.s1)
                }
            }
            .offset(x: selected ? -1 : 0, y: selected ? -1 : 0)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .animation(Motion.stateChange(reduceMotion: reduceMotion), value: selected)
        .animation(Motion.stateChange(reduceMotion: reduceMotion), value: hovered)
        .accessibilityLabel(item.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder private var background: some View {
        if selected {
            PlaygroundCardShape(
                radius: Radius.md, fill: Theme.sidebarSelected, edge: Theme.sidebarSelectedEdge,
                shadow: Metrics.sidebarRowShadow)
        } else if hovered {
            RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                .fill(Theme.surface)
                .overlay {
                    RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                        .strokeBorder(Theme.controlEdge, lineWidth: Metrics.edgeWidth)
                }
        }
    }
}

/// A screen's tile: its colour in a small rounded square with an ink outline and the screen's glyph. The current
/// screen's tile tips a few degrees.
struct SidebarTile: View {
    let symbol: String
    let fill: Color
    let glyph: Color
    var tilted = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
        Image(systemName: symbol)
            .symbolVariant(.fill)
            .font(.system(size: Metrics.tileGlyph, weight: .semibold))
            .foregroundStyle(glyph)
            .frame(width: Metrics.tileSize, height: Metrics.tileSize)
            .background(shape.fill(fill))
            .overlay(shape.strokeBorder(Theme.edge, lineWidth: Metrics.edgeWidth))
            .rotationEffect(.degrees(tilted ? -6 : 0))
            .accessibilityHidden(true)
    }
}

/// The vault's live state in words, led by its tone's mark, in a Playground capsule at the foot of the rail.
/// Nothing pulses.
struct StatusLine: View {
    let tone: Tone
    let label: String
    var detail: String?

    var body: some View {
        HStack(spacing: Space.s2) {
            ToneMark(tone: tone)
            Text(label)
                .textRole(.caption, lineBox: false)
                .foregroundStyle(Theme.inkMuted)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Space.s3)
        .frame(minHeight: Metrics.controlMd)
        .surface(Theme.surfaceRaised, edge: Theme.controlEdge, lineWidth: Metrics.edgeWidth)
        .help(detail ?? label)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(detail ?? "")
    }
}
