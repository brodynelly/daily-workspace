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

/// The main-window colour roles: warm neutral surfaces, subtle source colours and an indigo action accent.
/// Every text and mark pair keeps WCAG AA (`DesignSystemTests`).
extension ColorToken {
    // Surfaces: the warm page, white cards, and the quiet fills between them.
    static let surface = ColorToken("surface", light: "#faf9f6", dark: "#191b20")
    static let surfaceRaised = ColorToken("surface-raised", light: "#ffffff", dark: "#25282e")
    static let surfaceMuted = ColorToken("surface-muted", light: "#f5f3ef", dark: "#202329")
    static let fill = ColorToken("fill", light: "#f0eee9", dark: "#30343c")
    static let fillStrong = ColorToken("fill-strong", light: "#e8e5df", dark: "#393e48")
    static let controlSelected = ColorToken("control-selected", light: "#f0eee9", dark: "#393e48")
    static let surfaceOverlay = ColorToken("surface-overlay", light: "#ffffff", dark: "#25282e")
    static let field = ColorToken("field", light: "#ffffff", dark: "#202329")
    static let scrim = ColorToken("scrim", light: "#17142b", dark: "#000000", lightAlpha: 0.35, darkAlpha: 0.55)
    static let banner = ColorToken("banner", light: "#17142b", dark: "#2a2550")
    /// The disabled ground: the quiet fill, never opacity.
    static let surfaceDisabled = ColorToken("surface-disabled", light: "#e9e4ff", dark: "#2a2550")
    /// The sidebar rail: white in light, a step above the page in dark.
    static let sidebar = ColorToken("sidebar", light: "#f5f3ef", dark: "#202329")
    /// The sidebar's current screen: a card on the rail, outlined in ink (light) or the accent (dark), where the
    /// ink edge would vanish.
    static let sidebarSelected = ColorToken("sidebar-selected", light: "#e8e5df", dark: "#393e48")
    static let sidebarSelectedEdge = ColorToken("sidebar-selected-edge", light: "#666d77", dark: "#a4acb8")

    // Lines. Under Increase Contrast, hairlines and decorative edges reach 3:1 on the surfaces and the fills:
    // ink-muted's light value and border-strong's dark one.
    static let separator = ColorToken(
        "separator", light: "#e4e0d9", dark: "#3b4049", increasedContrast: (light: "#454b55", dark: "#a4acb8"))
    static let border = ColorToken(
        "border", light: "#d2cec6", dark: "#4b515d", increasedContrast: (light: "#454b55", dark: "#a4acb8"))
    static let borderStrong = ColorToken("border-strong", light: "#666d77", dark: "#a4acb8")
    /// The quiet edge shared by cards and tiles.
    static let edge = ColorToken("edge", light: "#d2cec6", dark: "#4b515d")
    /// The outline of a control (field, button, key cap): the ink edge in light, a 3:1 lavender in dark, where the
    /// card edge would vanish into the page.
    static let controlEdge = ColorToken("control-edge", light: "#666d77", dark: "#a4acb8")

    // Text. Under Increase Contrast, muted ink takes ink-body's values, and disabled ink the lines' values.
    static let ink = ColorToken("ink", light: "#22252b", dark: "#f5f3ef")
    static let inkBody = ColorToken("ink-body", light: "#30343b", dark: "#e8e5df")
    static let inkMuted = ColorToken(
        "ink-muted", light: "#555d68", dark: "#c5cbd4", increasedContrast: (light: "#30343b", dark: "#e8e5df"))
    static let inkSubdued = ColorToken(
        "ink-subdued", light: "#555d68", dark: "#c5cbd4", increasedContrast: (light: "#30343b", dark: "#e8e5df"))
    static let inkDisabled = ColorToken(
        "ink-disabled", light: "#858b94", dark: "#89929e", increasedContrast: (light: "#555d68", dark: "#a4acb8"))
    static let inkOnBanner = ColorToken("ink-on-banner", light: "#ffffff", dark: "#f5f3ff")

    // Accent: Brody acts (selection, focus, links, the next step).
    static let accent = ColorToken("accent", light: "#4a4a8a", dark: "#9c9ce5")
    static let accentHover = ColorToken("accent-hover", light: "#393977", dark: "#b2b2f0")
    static let inkOnAccent = ColorToken("ink-on-accent", light: "#ffffff", dark: "#191b20")
    static let accentText = ColorToken("accent-text", light: "#43437f", dark: "#b2b2f0")
    static let accentSoft = ColorToken("accent-soft", light: "#eae9f5", dark: "#34344d")
    static let focusRing = ColorToken("focus-ring", light: "#4a4a8a", dark: "#b2b2f0")
    /// The lilac of the one primary button, always with ink on it.
    static let highlight = ColorToken("highlight", light: "#dcd7ee", dark: "#b2a9da")
    static let inkOnHighlight = ColorToken("ink-on-highlight", light: "#22252b", dark: "#191b20")

    // Toast and charts.
    static let toast = ColorToken("toast", light: "#17142b", dark: "#2a2550")
    static let inkOnToast = ColorToken("ink-on-toast", light: "#ffffff", dark: "#ffffff")
    static let toastAction = ColorToken("toast-action", light: "#ffd23f", dark: "#ffd23f")
    static let chart1 = ColorToken("chart-1", light: "#2b59ff", dark: "#6f8cff")
    static let chart2 = ColorToken("chart-2", light: "#8b5cf6", dark: "#a78bfa")
    static let chart3 = ColorToken("chart-3", light: "#00a98f", dark: "#2ee6c4")
    static let chart4 = ColorToken("chart-4", light: "#ff8a3d", dark: "#ffa05c")
    static let chart5 = ColorToken("chart-5", light: "#f0458b", dark: "#ff7eb0")
    /// Reserved for AI output.
    static let ai = ColorToken("ai", light: "#7c3aed", dark: "#a78bfa")
    static let chartMuted = ColorToken("chart-muted", light: "#cfc8ee", dark: "#3f3870")
    static let chartGrid = ColorToken("chart-grid", light: "#e9e4ff", dark: "#2a2550")

    // Status: each with a soft ground.
    static let success = ColorToken("success", light: "#00785a", dark: "#2ee6a8")
    static let successSoft = ColorToken("success-soft", light: "#dbf7ec", dark: "#133a30")
    static let danger = ColorToken("danger", light: "#c81e3a", dark: "#ff7a8c")
    static let inkOnDanger = ColorToken("ink-on-danger", light: "#ffffff", dark: "#17142b")
    static let dangerSoft = ColorToken("danger-soft", light: "#ffe4ea", dark: "#3d1a2a")
    static let warning = ColorToken("warning", light: "#9c4a00", dark: "#ffb25c")
    static let warningSoft = ColorToken("warning-soft", light: "#fff0dc", dark: "#3d2a14")
    static let info = ColorToken("info", light: "#2448e0", dark: "#a3b4ff")
    static let infoSoft = ColorToken("info-soft", light: "#e2e8ff", dark: "#2a2e66")

    // One colour per screen: the sidebar tile and the screen's own accents. Glyphs on a tile are ink, except on
    // the Projects blue, which takes white (`inkOnAccent`).
    static let tileToday = ColorToken("tile-today", light: "#e5d7bd", dark: "#9b8663")
    static let tileProjects = ColorToken("tile-projects", light: "#4a4a8a", dark: "#8f8fd3")
    static let tileOpenLoops = ColorToken("tile-open-loops", light: "#e5c8d0", dark: "#ae788b")
    static let tileNotes = ColorToken("tile-notes", light: "#c5ded5", dark: "#79a494")
    static let tileCalendar = ColorToken("tile-calendar", light: "#e9d2bf", dark: "#af8f72")
    static let tileAssistant = ColorToken("tile-assistant", light: "#d9d4e9", dark: "#9990bb")
    static let tileFeed = ColorToken("tile-feed", light: "#cbdde6", dark: "#80a0b0")
    static let tileMail = ColorToken("tile-mail", light: "#e9d0c9", dark: "#ae8376")
    static let tileReminders = ColorToken("tile-reminders", light: "#d8e3cb", dark: "#91a477")

    // Playroom washes (owner decision 2026-12-05): soft card grounds for the colourful cards on Today and the
    // Projects screen. Pastel in light, deep in dark, so `ink`, `inkBody` and `inkMuted` keep 4.5:1 on each in
    // both appearances (`PlaygroundThemeTests`). Cobalt is the one loud ground, with `inkOnAccent` on it.
    static let washPeach = ColorToken("wash-peach", light: "#f6ede6", dark: "#332923")
    static let washButter = ColorToken("wash-butter", light: "#f7f2e5", dark: "#353124")
    static let washLilac = ColorToken("wash-lilac", light: "#f0eef7", dark: "#302e3c")
    static let washMint = ColorToken("wash-mint", light: "#ebf3ef", dark: "#27352f")
    static let washSky = ColorToken("wash-sky", light: "#edf3f6", dark: "#27333a")
    static let washRose = ColorToken("wash-rose", light: "#f7eef1", dark: "#392c32")
    static let washCobalt = ColorToken("wash-cobalt", light: "#4a4a8a", dark: "#b2a9da")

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
