import AppKit
import SwiftUI

/// The Quick Panel's visual system: the macOS Frosted Panel (`frosted_panel.lua`) palette, typography,
/// surfaces, status indicators, and motion tokens. Kept separate from the main window's `Theme` tokens.
enum PascalInk {
    private static func rgba(_ red: Double, _ green: Double, _ blue: Double, _ alpha: Double = 1) -> Color {
        Color(.sRGB, red: red / 255, green: green / 255, blue: blue / 255, opacity: alpha)
    }

    // Surfaces & grounds, back to front.
    /// Frosted panel base (`rgba(44, 44, 47, 0.88)`).
    static let overlay = rgba(44, 44, 47, 0.88)
    /// Floating mode switcher dock pill (`rgba(34, 34, 38, 0.72)`).
    static let band = rgba(34, 34, 38, 0.72)
    /// Floating confirmation/error toast pill (`rgba(34, 34, 38, 0.88)`).
    static let toast = rgba(34, 34, 38, 0.88)
    /// Translucent inner card surface (`rgba(255, 255, 255, 0.04)`).
    static let pane = rgba(255, 255, 255, 0.04)
    /// Key cap & badge pill fill (`rgba(255, 255, 255, 0.08)`).
    static let header = rgba(255, 255, 255, 0.08)
    /// Elevated modal/popover surface for ⌘K palette and AI lists (`rgba(34, 34, 38, 0.94)`).
    static let titleBox = rgba(34, 34, 38, 0.94)
    /// Selected row highlight (`rgba(255, 255, 255, 0.07)`).
    static let selection = rgba(255, 255, 255, 0.07)
    /// Hover surface for circular icon buttons & interactive rows (`rgba(255, 255, 255, 0.08)`).
    static let hover = rgba(255, 255, 255, 0.08)
    /// Active pill fill in dock & segmented controls (`rgba(255, 255, 255, 0.14)`).
    static let activePill = rgba(255, 255, 255, 0.14)
    /// Scrim behind modal overlays.
    static let scrim = Color.black.opacity(0.45)

    // Hairline borders & rules.
    /// Focused search field or active card border (`rgba(255, 255, 255, 0.24)`).
    static let activeRule = rgba(255, 255, 255, 0.24)
    /// Search pill resting border (`rgba(255, 255, 255, 0.16)`).
    static let searchRule = rgba(255, 255, 255, 0.16)
    /// Outer panel inner hairline (`rgba(255, 255, 255, 0.12)`).
    static let idleRule = rgba(255, 255, 255, 0.12)
    /// Subtle card & divider hairline (`rgba(255, 255, 255, 0.07)`).
    static let subtleRule = rgba(255, 255, 255, 0.07)

    // Text hierarchy.
    /// Panel title, section headings, active pill text (`#ffffff`).
    static let title = rgba(255, 255, 255)
    /// Primary labels, tool names, search input (`rgba(255, 255, 255, 0.88)`).
    static let primary = rgba(255, 255, 255, 0.88)
    /// Standard row labels, key caps, badge text (`rgba(255, 255, 255, 0.75)`).
    static let footer = rgba(255, 255, 255, 0.75)
    /// Inactive dock labels & search glyph (`rgba(255, 255, 255, 0.65)`).
    static let inactiveTitle = rgba(255, 255, 255, 0.65)
    /// Empty states & search placeholder (`rgba(255, 255, 255, 0.50)`).
    static let empty = rgba(255, 255, 255, 0.50)
    /// Section context counts, chevrons, selection hints (`rgba(255, 255, 255, 0.45)`).
    static let meta = rgba(255, 255, 255, 0.45)
    /// Dimmed row context column (`rgba(255, 255, 255, 0.40)`).
    static let context = rgba(255, 255, 255, 0.40)

    // Semantic signals.
    /// Running / active blue (`#64a8ff`).
    static let cyan = rgba(100, 168, 255)
    /// Warm amber for stale / caution / highlights (`#febc2e`).
    static let gold = rgba(254, 188, 46)
    /// Attention / alert coral (`#ff6b6b`).
    static let coral = rgba(255, 107, 107)
    /// Warning notice amber (`#febc2e`).
    static let notice = rgba(254, 188, 46)
    /// Idle / unknown status dot fill (`rgba(255, 255, 255, 0.35)`).
    static let dotIdle = rgba(255, 255, 255, 0.35)
}

/// The frosted panel typography: macOS SF Pro system sans for UI copy and SF Mono for badges, commands, and code.
enum PascalType {
    static func name(_ preferred: String) -> String {
        preferred == "VGA" ? (BundledFonts.vgaName ?? preferred) : preferred
    }

    static func font(_ size: CGFloat, preferred: String) -> Font {
        let selected = name(preferred)
        if !selected.isEmpty, selected != "System", NSFont(name: selected, size: size) != nil {
            return .custom(selected, size: size, relativeTo: .body)
        }
        return .system(size: size)
    }

    static func monoFont(_ size: CGFloat, weight: Font.Weight? = nil) -> Font {
        .system(size: size, weight: weight ?? .regular, design: .monospaced)
    }

    /// Base label size for panel rows (`14.25pt` in `frosted_panel.lua`).
    static let baseSize: CGFloat = 14.25
}

/// Geometry, spacing, and animation timings from `frosted_panel.lua`.
enum PascalMetrics {
    static let panelCornerRadius: CGFloat = 20
    static let modalCornerRadius: CGFloat = 16
    static let cardCornerRadius: CGFloat = 12
    static let rowCornerRadius: CGFloat = 8
    static let pillCornerRadius: CGFloat = 16

    /// Top header & bottom dock spacing.
    static let bandHeight: CGFloat = 29
    /// One selectable list row (`.row { height: 36px }`).
    static let rowHeight: CGFloat = 36
    /// A section heading row (`.section { height: 40px }`).
    static let sectionHeight: CGFloat = 40
    static let sectionSpacing: CGFloat = 8
    static let playlistRowHeight: CGFloat = 32
    static let playlistSpacing: CGFloat = 2
    /// Search pill height (`.search { height: 32px }`).
    static let searchHeight: CGFloat = 32
    static let searchCornerRadius: CGFloat = 16
    /// Legacy table header height preserved for layout math compatibility.
    static let headerHeight: CGFloat = 27
    /// Content inset inside a frosted card pane.
    static let paneInsets = EdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 12)
    static let innerRuleInset: CGFloat = 0.5
    static let titleLift: CGFloat = 0

    /// Standard frosted panel transition (`0.14s ease`).
    static var motion: Animation { .easeOut(duration: 0.14) }
    /// Toast enter/exit transition (`0.16s ease`).
    static var toastMotion: Animation { .easeOut(duration: 0.16) }
}

/// A translucent frosted card container used for sidebars, previews, boards, and monitor widgets.
struct PascalPane<Content: View>: View {
    let title: String
    let active: Bool
    var showsHeader: Bool = false
    @ViewBuilder var content: Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(_ title: String, active: Bool, showsHeader: Bool = false, @ViewBuilder content: () -> Content) {
        self.title = title
        self.active = active
        self.showsHeader = showsHeader
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if showsHeader && !title.isEmpty {
                Text(title)
                    .panelFont(13, weight: .semibold)
                    .foregroundStyle(active ? PascalInk.title : PascalInk.inactiveTitle)
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
            }
            content
        }
        .padding(PascalMetrics.paneInsets)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: PascalMetrics.cardCornerRadius, style: .continuous)
                .fill(PascalInk.pane)
        )
        .overlay(
            RoundedRectangle(cornerRadius: PascalMetrics.cardCornerRadius, style: .continuous)
                .strokeBorder(active ? PascalInk.activeRule : PascalInk.subtleRule, lineWidth: 0.5)
        )
        .animation(reduceMotion ? nil : PascalMetrics.motion, value: active)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }
}

/// 8pt status dot matching `.dot` in `frosted_panel.lua`
/// (coral glow for attention, blue for running, hollow for unknown).
struct QuickPanelStatusDot: View {
    let status: String

    private enum Kind { case attention, running, stale, idle, unknown, none }

    private var kind: Kind {
        let lower = status.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower.isEmpty { return .none }
        if lower.contains("attention") || lower.contains("needs you") || lower == "question" || lower == "conflict" {
            return .attention
        }
        if lower == "running" || lower == "active" || lower == "busy" || lower == "working" || lower == "streaming" {
            return .running
        }
        if lower == "stale" {
            return .stale
        }
        if lower == "idle" || lower == "completed" || lower == "ready" || lower == "waiting" {
            return .idle
        }
        return .unknown
    }

    var body: some View {
        Group {
            switch kind {
            case .attention:
                Circle()
                    .fill(PascalInk.coral)
                    .shadow(color: PascalInk.coral.opacity(0.75), radius: 3)
            case .running:
                Circle().fill(PascalInk.cyan)
            case .stale:
                Circle().fill(PascalInk.gold)
            case .idle:
                Circle().fill(PascalInk.dotIdle)
            case .unknown:
                Circle().strokeBorder(PascalInk.dotIdle, lineWidth: 1)
            case .none:
                Circle().fill(.clear)
            }
        }
        .frame(width: 8, height: 8)
    }
}

/// Monospaced pill badge matching `.badge` (`height: 16pt`, `minWidth: 28pt`, `rgba(255,255,255,0.08)`).
struct QuickPanelBadgePill: View {
    let text: String
    var tint: Color = PascalInk.footer
    var background: Color = PascalInk.header

    var body: some View {
        Text(text)
            .panelMonoFont(11, weight: .medium)
            .foregroundStyle(tint)
            .lineLimit(1)
            .padding(.horizontal, 6)
            .frame(minWidth: 28, minHeight: 16)
            .frame(height: 16)
            .background(Capsule().fill(background))
    }
}

/// Section header matching `.section` (`height: 40pt`, 14pt semibold white + dimmed `· context`).
struct QuickPanelSectionHeader: View {
    let title: String
    var context: String = ""

    var body: some View {
        HStack(spacing: 6) {
            Text(title)
                .panelFont(14, weight: .semibold)
                .foregroundStyle(PascalInk.title)
                .lineLimit(1)
            if !context.isEmpty {
                Text("· \(context)")
                    .panelFont(14, weight: .medium)
                    .foregroundStyle(PascalInk.meta)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.bottom, 6)
        .frame(height: PascalMetrics.sectionHeight, alignment: .bottomLeading)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// Circular translucent icon button matching `.button` (`24x24pt`, `border-radius: 12px`, hover tint).
struct QuickPanelCircleButton: View {
    let systemName: String
    let label: String
    let action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(hovered ? PascalInk.title : PascalInk.primary)
                .frame(width: 24, height: 24)
                .background(Circle().fill(hovered ? PascalInk.hover : PascalInk.pane))
                .overlay(Circle().strokeBorder(hovered ? PascalInk.searchRule : PascalInk.subtleRule, lineWidth: 0.5))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .animation(reduceMotion ? nil : PascalMetrics.motion, value: hovered)
        .help(label)
        .accessibilityLabel(label)
    }
}

private struct PascalSelectionModifier: ViewModifier {
    let selected: Bool
    let focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: PascalMetrics.rowCornerRadius, style: .continuous)
                    .fill(selected ? (focused ? PascalInk.selection : PascalInk.selection.opacity(0.5)) : .clear)
            )
            .animation(reduceMotion ? nil : PascalMetrics.motion, value: selected)
    }
}

extension View {
    /// The selected-row rounded band (`8pt` continuous corner radius). `focused: false` dims it when unfocused.
    func pascalSelection(_ selected: Bool, focused: Bool = true) -> some View {
        modifier(PascalSelectionModifier(selected: selected, focused: focused))
    }
}
