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

/// One colour role of the Playground design system: its exact light and dark values. Light is the default; dark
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
        return NSColor(name: NSColor.Name("playground." + name)) { appearance in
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

/// The colour roles of the Playground design system (owner's choice, 2026-12-05): a lavender page, white cards with
/// ink outlines and hard offset shadows, a blue accent for selection and focus, a yellow highlight for the one
/// primary action, and one colour per screen. Every text and mark pair keeps WCAG AA (`DesignSystemTests`).
extension ColorToken {
    // Surfaces: the lavender page, white raised cards, and the quiet fills between them.
    static let surface = ColorToken("surface", light: "#f1eeff", dark: "#14112a")
    static let surfaceRaised = ColorToken("surface-raised", light: "#ffffff", dark: "#221e42")
    static let surfaceMuted = ColorToken("surface-muted", light: "#f7f5ff", dark: "#1a1634")
    static let fill = ColorToken("fill", light: "#e9e4ff", dark: "#2a2550")
    static let fillStrong = ColorToken("fill-strong", light: "#ddd6fa", dark: "#342e63")
    static let controlSelected = ColorToken("control-selected", light: "#ffffff", dark: "#342e63")
    static let surfaceOverlay = ColorToken("surface-overlay", light: "#ffffff", dark: "#221e42")
    static let field = ColorToken("field", light: "#ffffff", dark: "#1a1634")
    static let scrim = ColorToken("scrim", light: "#17142b", dark: "#000000", lightAlpha: 0.35, darkAlpha: 0.55)
    static let banner = ColorToken("banner", light: "#17142b", dark: "#2a2550")
    /// The disabled ground: the quiet fill, never opacity.
    static let surfaceDisabled = ColorToken("surface-disabled", light: "#e9e4ff", dark: "#2a2550")
    /// The sidebar rail: white in light, a step above the page in dark.
    static let sidebar = ColorToken("sidebar", light: "#ffffff", dark: "#1c1838")
    /// The sidebar's current screen: a card on the rail, outlined in ink (light) or the accent (dark), where the
    /// ink edge would vanish.
    static let sidebarSelected = ColorToken("sidebar-selected", light: "#ffffff", dark: "#2a2550")
    static let sidebarSelectedEdge = ColorToken("sidebar-selected-edge", light: "#17142b", dark: "#4263ff")

    // Lines. Under Increase Contrast, hairlines and decorative edges reach 3:1 on the surfaces and the fills:
    // ink-muted's light value and border-strong's dark one.
    static let separator = ColorToken(
        "separator", light: "#d9d2f3", dark: "#322c5c", increasedContrast: (light: "#4a4566", dark: "#8a83b5"))
    static let border = ColorToken(
        "border", light: "#b9b0de", dark: "#3f3870", increasedContrast: (light: "#4a4566", dark: "#8a83b5"))
    static let borderStrong = ColorToken("border-strong", light: "#6e6896", dark: "#8a83b5")
    /// The ink outline every card, button and tile draws, and the colour of their hard offset shadow.
    static let edge = ColorToken("edge", light: "#17142b", dark: "#050410")
    /// The outline of a control (field, button, key cap): the ink edge in light, a 3:1 lavender in dark, where the
    /// card edge would vanish into the page.
    static let controlEdge = ColorToken("control-edge", light: "#17142b", dark: "#8a83b5")

    // Text. Under Increase Contrast, muted ink takes ink-body's values, and disabled ink the lines' values.
    static let ink = ColorToken("ink", light: "#17142b", dark: "#f5f3ff")
    static let inkBody = ColorToken("ink-body", light: "#221e3d", dark: "#e4e0fa")
    static let inkMuted = ColorToken(
        "ink-muted", light: "#4a4566", dark: "#c2bce8", increasedContrast: (light: "#221e3d", dark: "#e4e0fa"))
    static let inkSubdued = ColorToken(
        "ink-subdued", light: "#4a4566", dark: "#c2bce8", increasedContrast: (light: "#221e3d", dark: "#e4e0fa"))
    static let inkDisabled = ColorToken(
        "ink-disabled", light: "#8f89ad", dark: "#6e6896", increasedContrast: (light: "#4a4566", dark: "#8a83b5"))
    static let inkOnBanner = ColorToken("ink-on-banner", light: "#ffffff", dark: "#f5f3ff")

    // Accent: Brody acts (selection, focus, links, the next step).
    static let accent = ColorToken("accent", light: "#2b59ff", dark: "#4263ff")
    static let accentHover = ColorToken("accent-hover", light: "#1f47e0", dark: "#5a78ff")
    static let inkOnAccent = ColorToken("ink-on-accent", light: "#ffffff", dark: "#ffffff")
    static let accentText = ColorToken("accent-text", light: "#2448e0", dark: "#a3b4ff")
    static let accentSoft = ColorToken("accent-soft", light: "#e2e8ff", dark: "#2a2e66")
    static let focusRing = ColorToken("focus-ring", light: "#2b59ff", dark: "#6f8cff")
    /// The yellow of the one primary button and Today, always with ink on it.
    static let highlight = ColorToken("highlight", light: "#ffd23f", dark: "#ffd23f")
    static let inkOnHighlight = ColorToken("ink-on-highlight", light: "#17142b", dark: "#17142b")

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
    static let tileToday = ColorToken("tile-today", light: "#ffd23f", dark: "#ffd23f")
    static let tileProjects = ColorToken("tile-projects", light: "#2b59ff", dark: "#4f74ff")
    static let tileOpenLoops = ColorToken("tile-open-loops", light: "#ff7eb0", dark: "#ff7eb0")
    static let tileNotes = ColorToken("tile-notes", light: "#00c2a8", dark: "#00c2a8")
    static let tileCalendar = ColorToken("tile-calendar", light: "#ff9a52", dark: "#ff9a52")
    static let tileAssistant = ColorToken("tile-assistant", light: "#a78bfa", dark: "#a78bfa")
    static let tileFeed = ColorToken("tile-feed", light: "#3ec4ff", dark: "#3ec4ff")
    static let tileMail = ColorToken("tile-mail", light: "#ff6b4a", dark: "#ff6b4a")
    static let tileReminders = ColorToken("tile-reminders", light: "#8ee04b", dark: "#8ee04b")

    // Playroom washes (owner decision 2026-12-05): soft card grounds for the colourful cards on Today and the
    // Projects screen. Pastel in light, deep in dark, so `ink`, `inkBody` and `inkMuted` keep 4.5:1 on each in
    // both appearances (`PlaygroundThemeTests`). Cobalt is the one loud ground, with `inkOnAccent` on it.
    static let washPeach = ColorToken("wash-peach", light: "#f9c9b0", dark: "#4a2a20")
    static let washButter = ColorToken("wash-butter", light: "#f8dc61", dark: "#3f3510")
    static let washLilac = ColorToken("wash-lilac", light: "#ddd6fb", dark: "#2f2a5c")
    static let washMint = ColorToken("wash-mint", light: "#cdeedd", dark: "#163a2e")
    static let washSky = ColorToken("wash-sky", light: "#cfe8fb", dark: "#15334a")
    static let washRose = ColorToken("wash-rose", light: "#fbd3e3", dark: "#45192d")
    static let washCobalt = ColorToken("wash-cobalt", light: "#293dc5", dark: "#2a3bb8")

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
