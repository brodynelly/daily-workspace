import AppKit
import SwiftUI

/// The Quick Panel's visual system: the macOS Frosted Panel (`frosted_panel.lua`) palette, typography,
/// surfaces, status indicators, and motion tokens. Kept separate from the main window's `Theme` tokens.
enum PascalInk {
    private static func rgba(_ red: Double, _ green: Double, _ blue: Double, _ alpha: Double = 1) -> Color {
        Color(.sRGB, red: red / 255, green: green / 255, blue: blue / 255, opacity: alpha)
    }

    // Surfaces & grounds, back to front.
    /// Panel base tint over the `.hudWindow` glass: dark and translucent so the blur shows through.
    static let overlay = rgba(28, 28, 32, 0.74)
    /// Opaque panel base when glass is off or Reduce Transparency is on.
    static let overlayOpaque = rgba(30, 30, 34)
    /// Footer action bar band, a shade off the panel base.
    static let footerBar = rgba(255, 255, 255, 0.03)
    /// Floating confirmation/error toast pill.
    static let toast = rgba(40, 40, 46, 0.96)
    /// Translucent inner card surface.
    static let pane = rgba(255, 255, 255, 0.04)
    /// Key cap & badge fill.
    static let header = rgba(255, 255, 255, 0.08)
    /// Elevated popover surface for the ⌘K action panel and AI lists.
    static let titleBox = rgba(36, 36, 41, 0.97)
    /// Selected row highlight.
    static let selection = rgba(255, 255, 255, 0.10)
    /// Hover surface for buttons & interactive rows (always weaker than `selection`).
    static let hover = rgba(255, 255, 255, 0.06)
    /// Active pill fill in tabs & segmented controls.
    static let activePill = rgba(255, 255, 255, 0.12)
    /// Scrim behind modal overlays (light, so the panel stays readable behind a popover).
    static let scrim = Color.black.opacity(0.28)

    // Hairline borders & rules.
    /// Focused field or active card border.
    static let activeRule = rgba(255, 255, 255, 0.20)
    /// Outer panel inner hairline.
    static let idleRule = rgba(255, 255, 255, 0.10)
    /// Subtle card & divider hairline.
    static let subtleRule = rgba(255, 255, 255, 0.07)
    /// Full-width separators (under the search bar, above the footer bar).
    static let separator = rgba(255, 255, 255, 0.08)

    // Text hierarchy. Prefer the four tiers `title`, `primary`, `secondary`, `tertiary`; the older names
    // below them are kept for existing call sites and sit between those tiers.
    /// Headings and selected or emphasised text.
    static let title = rgba(255, 255, 255)
    /// Row titles, field text, body copy.
    static let primary = rgba(255, 255, 255, 0.92)
    /// Row subtitles, accessories, section labels, footer text.
    static let secondary = rgba(255, 255, 255, 0.55)
    /// Counts, placeholders' quieter neighbours, disabled text, axis labels.
    static let tertiary = rgba(255, 255, 255, 0.38)
    /// Key cap glyphs and badge text.
    static let footer = rgba(255, 255, 255, 0.72)
    /// Inactive tab labels & the search glyph.
    static let inactiveTitle = rgba(255, 255, 255, 0.60)
    /// Section counts, chevrons, selection hints.
    static let meta = rgba(255, 255, 255, 0.46)

    // Semantic signals.
    /// Running / active blue (`#64a8ff`).
    static let cyan = rgba(100, 168, 255)
    /// Warm amber for stale / caution / highlights (`#febc2e`).
    static let gold = rgba(254, 188, 46)
    /// Attention / alert coral (`#ff6b6b`).
    static let coral = rgba(255, 107, 107)
    /// Warning notice amber (`#febc2e`).
    static let notice = rgba(254, 188, 46)
    /// Idle / unknown status dot fill.
    static let dotIdle = rgba(255, 255, 255, 0.35)
    /// Tag grounds for the signals (text in the signal colour on these).
    static let cyanSoft = rgba(100, 168, 255, 0.15)
    static let goldSoft = rgba(254, 188, 46, 0.15)
    static let coralSoft = rgba(255, 107, 107, 0.15)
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

/// Geometry, spacing, and animation timings. Raycast-proportioned: a 52 pt search bar, 36 pt rows, quiet 30 pt
/// section labels and a 40 pt footer action bar.
enum PascalMetrics {
    /// The panel's logical size at Interface Size Default (Raycast-proportioned). The window is this times
    /// `QuickPanelInterfaceSize.scale`, clamped to the screen.
    static let panelSize = CGSize(width: 880, height: 560)

    // Corner radii, outermost first. All continuous.
    static let panelCornerRadius: CGFloat = 16
    /// Popovers over the panel: the ⌘K action panel and AI menus.
    static let modalCornerRadius: CGFloat = 12
    /// Frosted cards, tiles and panes.
    static let cardCornerRadius: CGFloat = 10
    /// Selected and hovered rows.
    static let rowCornerRadius: CGFloat = 8
    /// Small buttons and fields.
    static let controlCornerRadius: CGFloat = 6
    /// Status tags and count badges.
    static let tagCornerRadius: CGFloat = 5
    /// Key caps.
    static let keycapCornerRadius: CGFloat = 4

    // Bars.
    /// The search bar at the top of the panel, divided from the content by a hairline.
    static let topBarHeight: CGFloat = 52
    /// The footer action bar at the bottom of the panel.
    static let footerHeight: CGFloat = 40

    // Insets.
    /// Panel edge to list rows (rows draw their own selection inside this).
    static let listInset: CGFloat = 8
    /// Panel edge to cards, panes and headings.
    static let edgeInset: CGFloat = 16
    /// Leading and trailing padding inside a row.
    static let rowPadding: CGFloat = 10
    /// Gap between items inside a row (dot, title, subtitle, accessories).
    static let rowSpacing: CGFloat = 10
    /// Gap between cards and panes.
    static let cardSpacing: CGFloat = 10

    // Rows and controls.
    /// One selectable list row.
    static let rowHeight: CGFloat = 36
    /// One row in a popover menu (the ⌘K action panel, AI menus).
    static let menuRowHeight: CGFloat = 32
    /// A section label above a group of rows (text sits on its bottom edge).
    static let sectionHeight: CGFloat = 30
    static let sectionSpacing: CGFloat = 6
    static let playlistRowHeight: CGFloat = 32
    static let playlistSpacing: CGFloat = 2
    /// Height of a status tag or count badge.
    static let tagHeight: CGFloat = 18
    /// Side of a key cap.
    static let keycapSize: CGFloat = 20
    /// Side of a small icon button (back, close, clear).
    static let controlSize: CGFloat = 24
    /// Height of an inline search field inside a popover.
    static let searchHeight: CGFloat = 32
    /// Content inset inside a frosted card pane.
    static let paneInsets = EdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 12)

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
                    .panelText(.section)
                    .foregroundStyle(active ? PascalInk.footer : PascalInk.secondary)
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

/// 8pt status dot (coral glow for attention, blue for running, amber for stale, hollow for unknown).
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

/// A status tag or count badge: SF Pro 11 pt medium on a small rounded ground (Raycast's tag accessory).
/// Tinted tags pass the signal colour as `tint` and its soft ground (`PascalInk.cyanSoft`, …) as `background`.
struct QuickPanelBadgePill: View {
    let text: String
    var tint: Color = PascalInk.footer
    var background: Color = PascalInk.header

    var body: some View {
        Text(text)
            .panelText(.tag)
            .foregroundStyle(tint)
            .lineLimit(1)
            .padding(.horizontal, 6)
            .frame(minWidth: PascalMetrics.tagHeight)
            .frame(height: PascalMetrics.tagHeight)
            .background(
                RoundedRectangle(cornerRadius: PascalMetrics.tagCornerRadius, style: .continuous).fill(background)
            )
            .fixedSize()
    }
}

/// A quiet section label above a group of rows: 11 pt semibold secondary text with an optional tertiary count.
struct QuickPanelSectionHeader: View {
    let title: String
    var context: String = ""

    var body: some View {
        HStack(spacing: 6) {
            Text(title)
                .panelText(.section)
                .foregroundStyle(PascalInk.secondary)
                .lineLimit(1)
            if !context.isEmpty {
                Text(context)
                    .panelText(.section, weight: .regular)
                    .foregroundStyle(PascalInk.tertiary)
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

/// A small translucent icon button (back, close, clear): 24 pt rounded square with a hover tint.
struct QuickPanelCircleButton: View {
    let systemName: String
    let label: String
    let action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .panelIcon(.small)
                .foregroundStyle(hovered ? PascalInk.title : PascalInk.footer)
                .frame(width: PascalMetrics.controlSize, height: PascalMetrics.controlSize)
                .background(
                    RoundedRectangle(cornerRadius: PascalMetrics.controlCornerRadius, style: .continuous)
                        .fill(hovered ? PascalInk.activePill : PascalInk.hover)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .animation(reduceMotion ? nil : PascalMetrics.motion, value: hovered)
        .help(label)
        .accessibilityLabel(label)
    }
}

/// A full-width (or full-height) hairline separator.
struct QuickPanelHairline: View {
    var vertical = false

    var body: some View {
        Rectangle()
            .fill(PascalInk.separator)
            .frame(width: vertical ? 0.5 : nil, height: vertical ? nil : 0.5)
            .accessibilityHidden(true)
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
