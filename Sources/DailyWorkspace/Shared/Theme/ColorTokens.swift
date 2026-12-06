import AppKit
import SwiftUI

/// An sRGB colour with alpha, parsed from a CSS hex literal ("#1971c2").
struct RGBA: Hashable, Sendable {
    let red: Double
    let green: Double
    let blue: Double
    let alpha: Double

    init(hex: String, alpha: Double = 1) {
        let digits = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        guard digits.count == 6, let value = UInt32(digits, radix: 16) else {
            preconditionFailure("A colour token must be #rrggbb, got \(hex)")
        }
        red = Double((value >> 16) & 0xFF) / 255
        green = Double((value >> 8) & 0xFF) / 255
        blue = Double(value & 0xFF) / 255
        self.alpha = alpha
    }

    var nsColor: NSColor { NSColor(srgbRed: red, green: green, blue: blue, alpha: alpha) }

    /// WCAG 2.1 relative luminance (alpha ignored).
    var relativeLuminance: Double {
        func channel(_ value: Double) -> Double {
            value <= 0.040_45 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(red) + 0.7152 * channel(green) + 0.0722 * channel(blue)
    }

    /// WCAG 2.1 contrast ratio between two opaque colours.
    func contrast(with other: RGBA) -> Double {
        let lighter = max(relativeLuminance, other.relativeLuminance)
        let darker = min(relativeLuminance, other.relativeLuminance)
        return (lighter + 0.05) / (darker + 0.05)
    }
}

/// One colour role of the main-window design system: its exact light and dark values. Light is the default; dark
/// applies when the effective appearance is dark. A few roles (hairlines and quiet ink) also name stronger values
/// for Increase Contrast (System Settings › Accessibility › Display), taken from other roles, so lines and muted
/// text stay legible there; every other role keeps its values.
struct ColorToken: Hashable, Sendable {
    /// The light and dark values used while Increase Contrast is on.
    struct Contrast: Hashable, Sendable {
        let light: RGBA
        let dark: RGBA
    }

    let name: String
    let light: RGBA
    let dark: RGBA
    /// Stronger values for Increase Contrast, or nil to keep `light` and `dark` there too.
    let increasedContrast: Contrast?

    init(
        _ name: String, light: String, dark: String, lightAlpha: Double = 1, darkAlpha: Double = 1,
        increasedContrast: (light: String, dark: String)? = nil
    ) {
        self.name = name
        self.light = RGBA(hex: light, alpha: lightAlpha)
        self.dark = RGBA(hex: dark, alpha: darkAlpha)
        self.increasedContrast = increasedContrast.map {
            Contrast(light: RGBA(hex: $0.light), dark: RGBA(hex: $0.dark))
        }
    }

    func value(dark isDark: Bool, increasedContrast increased: Bool = false) -> RGBA {
        if increased, let contrast = increasedContrast { return isDark ? contrast.dark : contrast.light }
        return isDark ? dark : light
    }

    /// A dynamic colour that follows the drawing appearance: the macOS scheme, and Increase Contrast.
    var nsColor: NSColor {
        let light = light.nsColor
        let dark = dark.nsColor
        let contrastLight = increasedContrast?.light.nsColor ?? light
        let contrastDark = increasedContrast?.dark.nsColor ?? dark
        return NSColor(name: NSColor.Name("workspace." + name)) { appearance in
            switch (ColorToken.isDark(appearance), ColorToken.isIncreasedContrast(appearance)) {
            case (false, false): return light
            case (true, false): return dark
            case (false, true): return contrastLight
            case (true, true): return contrastDark
            }
        }
    }

    var color: Color { Color(nsColor: nsColor) }

    private static let appearances: [NSAppearance.Name] = [
        .aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua,
    ]

    static func isDark(_ appearance: NSAppearance) -> Bool {
        let match = appearance.bestMatch(from: appearances)
        return match == .darkAqua || match == .accessibilityHighContrastDarkAqua
    }

    /// Whether Increase Contrast is on for this appearance (its high-contrast variant matches best).
    static func isIncreasedContrast(_ appearance: NSAppearance) -> Bool {
        let match = appearance.bestMatch(from: appearances)
        return match == .accessibilityHighContrastAqua || match == .accessibilityHighContrastDarkAqua
    }
}

/// The main-window colour roles: minimalist neutral surfaces, monochrome primary CTAs, a restrained blue accent
/// and neutralized architectural washes. Every text and mark pair keeps WCAG AA (`DesignSystemTests`).
extension ColorToken {
    // Surfaces: airy neutral page, pure white elevated cards and fields, and quiet neutral fills.
    static let surface = ColorToken("surface", light: "#f9f9f9", dark: "#212121")
    static let surfaceRaised = ColorToken("surface-raised", light: "#ffffff", dark: "#2a2a2a")
    static let surfaceMuted = ColorToken("surface-muted", light: "#f4f4f4", dark: "#1b1b1b")
    static let fill = ColorToken("fill", light: "#efefef", dark: "#2f2f2f")
    static let fillStrong = ColorToken("fill-strong", light: "#e5e5e5", dark: "#3a3a3a")
    static let controlSelected = ColorToken("control-selected", light: "#ebebeb", dark: "#353535")
    static let surfaceOverlay = ColorToken("surface-overlay", light: "#ffffff", dark: "#2f2f2f")
    static let field = ColorToken("field", light: "#ffffff", dark: "#2a2a2a")
    static let scrim = ColorToken("scrim", light: "#0d0d0d", dark: "#000000", lightAlpha: 0.35, darkAlpha: 0.55)
    static let banner = ColorToken("banner", light: "#171717", dark: "#2f2f2f")
    /// The disabled ground: a quiet neutral fill, never opacity.
    static let surfaceDisabled = ColorToken("surface-disabled", light: "#f0f0f0", dark: "#262626")
    /// The sidebar rail: a soft neutral ground in light, deep charcoal in dark.
    static let sidebar = ColorToken("sidebar", light: "#f3f3f3", dark: "#171717")
    /// The sidebar's current screen: a crisp elevated pill on the rail.
    static let sidebarSelected = ColorToken("sidebar-selected", light: "#ffffff", dark: "#2a2a2a")
    static let sidebarSelectedEdge = ColorToken("sidebar-selected-edge", light: "#737373", dark: "#8a8a8a")

    // Lines. Under Increase Contrast, hairlines and decorative edges reach 3:1 on the surfaces and the fills:
    // ink-muted's light value and border-strong's dark one.
    static let separator = ColorToken(
        "separator", light: "#ebebeb", dark: "#323232", increasedContrast: (light: "#5d5d5d", dark: "#9e9e9e"))
    static let border = ColorToken(
        "border", light: "#dcdcdc", dark: "#424242", increasedContrast: (light: "#5d5d5d", dark: "#9e9e9e"))
    static let borderStrong = ColorToken("border-strong", light: "#6e6e6e", dark: "#9e9e9e")
    /// The quiet hairline shared by elevated cards and trays.
    static let edge = ColorToken("edge", light: "#e5e5e5", dark: "#363636")
    /// The 3:1 outline for controls that need a distinct boundary on every ground.
    static let controlEdge = ColorToken("control-edge", light: "#6e6e6e", dark: "#9e9e9e")

    // Text. Under Increase Contrast, muted ink takes ink-body's values, and disabled ink the lines' values.
    static let ink = ColorToken("ink", light: "#0d0d0d", dark: "#ffffff")
    static let inkBody = ColorToken("ink-body", light: "#2d2d2d", dark: "#ececec")
    static let inkMuted = ColorToken(
        "ink-muted", light: "#5d5d5d", dark: "#b4b4b4", increasedContrast: (light: "#2d2d2d", dark: "#ececec"))
    static let inkSubdued = ColorToken(
        "ink-subdued", light: "#5d5d5d", dark: "#b4b4b4", increasedContrast: (light: "#2d2d2d", dark: "#ececec"))
    static let inkDisabled = ColorToken(
        "ink-disabled", light: "#767676", dark: "#8a8a8a", increasedContrast: (light: "#5d5d5d", dark: "#9e9e9e"))
    static let inkOnBanner = ColorToken("ink-on-banner", light: "#ffffff", dark: "#ffffff")

    // Accent: restrained modern blue for focus, selection and interactive links (green stays reserved for success).
    static let accent = ColorToken("accent", light: "#0066cc", dark: "#60a5fa")
    static let accentHover = ColorToken("accent-hover", light: "#0052a3", dark: "#93c5fd")
    static let inkOnAccent = ColorToken("ink-on-accent", light: "#ffffff", dark: "#0d0d0d")
    static let accentText = ColorToken("accent-text", light: "#005bb5", dark: "#7cc0ff")
    static let accentSoft = ColorToken("accent-soft", light: "#ebf4ff", dark: "#1d3047")
    static let focusRing = ColorToken("focus-ring", light: "#0066cc", dark: "#60a5fa")
    /// High-contrast monochrome primary CTA: near-black in light, pure white in dark.
    static let highlight = ColorToken("highlight", light: "#0d0d0d", dark: "#ffffff")
    static let inkOnHighlight = ColorToken("ink-on-highlight", light: "#ffffff", dark: "#0d0d0d")

    // Toast and charts.
    static let toast = ColorToken("toast", light: "#171717", dark: "#2f2f2f")
    static let inkOnToast = ColorToken("ink-on-toast", light: "#ffffff", dark: "#ffffff")
    static let toastAction = ColorToken("toast-action", light: "#60a5fa", dark: "#60a5fa")
    static let chart1 = ColorToken("chart-1", light: "#0066cc", dark: "#60a5fa")
    static let chart2 = ColorToken("chart-2", light: "#7c3aed", dark: "#a78bfa")
    static let chart3 = ColorToken("chart-3", light: "#0d7a5f", dark: "#34d399")
    static let chart4 = ColorToken("chart-4", light: "#d97706", dark: "#fbbf24")
    static let chart5 = ColorToken("chart-5", light: "#db2777", dark: "#f472b6")
    /// Reserved for AI output.
    static let ai = ColorToken("ai", light: "#6d28d9", dark: "#a78bfa")
    static let chartMuted = ColorToken("chart-muted", light: "#d4d4d4", dark: "#424242")
    static let chartGrid = ColorToken("chart-grid", light: "#ebebeb", dark: "#323232")

    // Status: each with a soft ground. Green is strictly reserved for `success`.
    static let success = ColorToken("success", light: "#0d7a5f", dark: "#34d399")
    static let successSoft = ColorToken("success-soft", light: "#e6f7f2", dark: "#133329")
    static let danger = ColorToken("danger", light: "#c81e3a", dark: "#fb7185")
    static let inkOnDanger = ColorToken("ink-on-danger", light: "#ffffff", dark: "#0d0d0d")
    static let dangerSoft = ColorToken("danger-soft", light: "#fdecef", dark: "#3b1820")
    static let warning = ColorToken("warning", light: "#9a4d00", dark: "#fbbf24")
    static let warningSoft = ColorToken("warning-soft", light: "#fef3e2", dark: "#382812")
    static let info = ColorToken("info", light: "#005bb5", dark: "#7cc0ff")
    static let infoSoft = ColorToken("info-soft", light: "#ebf4ff", dark: "#1d3047")

    // Screen tiles: cohesive monochrome neutral surfaces, each keeping high contrast against `ink` (`tileGlyphToken`).
    static let tileToday = ColorToken("tile-today", light: "#efefef", dark: "#2c2c2c")
    static let tileProjects = ColorToken("tile-projects", light: "#e8eff7", dark: "#24303f")
    static let tileOpenLoops = ColorToken("tile-open-loops", light: "#eeeeee", dark: "#2d2d2d")
    static let tileNotes = ColorToken("tile-notes", light: "#ececec", dark: "#2e2e2e")
    static let tileCalendar = ColorToken("tile-calendar", light: "#ededed", dark: "#2b2b2b")
    static let tileAssistant = ColorToken("tile-assistant", light: "#ebebeb", dark: "#303030")
    static let tileFeed = ColorToken("tile-feed", light: "#eaeaea", dark: "#2f2f2f")
    static let tileMail = ColorToken("tile-mail", light: "#e9e9e9", dark: "#313131")
    static let tileReminders = ColorToken("tile-reminders", light: "#e8e8e8", dark: "#323232")

    // Neutralized architectural washes: barely-there near-neutral tints so cards stay calm and never compete with
    // content, while `ink`, `inkBody` and `inkMuted` keep 4.5:1+ on each. Cobalt carries the blue accent.
    static let washPeach = ColorToken("wash-peach", light: "#fcfbfa", dark: "#2a2827")
    static let washButter = ColorToken("wash-butter", light: "#fcfcfa", dark: "#2a2a27")
    static let washLilac = ColorToken("wash-lilac", light: "#fbfbfd", dark: "#28282b")
    static let washMint = ColorToken("wash-mint", light: "#fafcfb", dark: "#272a29")
    static let washSky = ColorToken("wash-sky", light: "#fafbfc", dark: "#27292b")
    static let washRose = ColorToken("wash-rose", light: "#fcfafb", dark: "#2b2829")
    static let washCobalt = ColorToken("wash-cobalt", light: "#0066cc", dark: "#60a5fa")

    /// Every role, so tests can check both schemes and every contrast pair.
    static let all: [ColorToken] = [
        .surface, .surfaceRaised, .surfaceMuted, .fill, .fillStrong, .controlSelected, .surfaceOverlay, .field,
        .scrim, .banner, .surfaceDisabled, .sidebar, .sidebarSelected, .sidebarSelectedEdge, .separator, .border,
        .borderStrong, .edge, .controlEdge, .ink, .inkBody, .inkMuted, .inkSubdued, .inkDisabled, .inkOnBanner,
        .accent, .accentHover, .inkOnAccent, .accentText, .accentSoft, .focusRing, .highlight, .inkOnHighlight,
        .toast, .inkOnToast, .toastAction, .chart1, .chart2, .chart3, .chart4, .chart5, .ai, .chartMuted,
        .chartGrid, .success, .successSoft, .danger, .inkOnDanger, .dangerSoft, .warning, .warningSoft, .info,
        .infoSoft, .tileToday, .tileProjects, .tileOpenLoops, .tileNotes, .tileCalendar, .tileAssistant,
        .tileFeed, .tileMail, .tileReminders, .washPeach, .washButter, .washLilac, .washMint, .washSky, .washRose,
        .washCobalt,
    ]
}
