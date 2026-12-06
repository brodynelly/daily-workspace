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

/// The main-window colour roles: OpenAI Apps SDK UI neutral surfaces, monochrome primary CTAs, restrained blue
/// accent and neutralized architectural washes. Every text and mark pair keeps WCAG AA (`DesignSystemTests`).
extension ColorToken {
    // Surfaces: airy neutral page, pure white / charcoal elevated cards, and quiet neutral fills.
    static let surface = ColorToken("surface", light: "#f9f9f9", dark: "#212121")
    static let surfaceRaised = ColorToken("surface-raised", light: "#ffffff", dark: "#303030")
    static let surfaceMuted = ColorToken("surface-muted", light: "#f3f3f3", dark: "#181818")
    static let fill = ColorToken("fill", light: "#ededed", dark: "#303030")
    static let fillStrong = ColorToken("fill-strong", light: "#dfdfdf", dark: "#393939")
    static let controlSelected = ColorToken("control-selected", light: "#ededed", dark: "#393939")
    static let surfaceOverlay = ColorToken("surface-overlay", light: "#ffffff", dark: "#303030")
    static let field = ColorToken("field", light: "#ffffff", dark: "#212121")
    static let scrim = ColorToken("scrim", light: "#000000", dark: "#000000", lightAlpha: 0.30, darkAlpha: 0.50)
    static let banner = ColorToken("banner", light: "#181818", dark: "#303030")
    /// The disabled ground: a quiet neutral fill, never opacity.
    static let surfaceDisabled = ColorToken("surface-disabled", light: "#f3f3f3", dark: "#282828")
    /// The sidebar rail: a soft neutral ground in light, deep charcoal in dark.
    static let sidebar = ColorToken("sidebar", light: "#f3f3f3", dark: "#181818")
    /// The sidebar's current screen: a crisp elevated pill on the rail.
    static let sidebarSelected = ColorToken("sidebar-selected", light: "#ffffff", dark: "#303030")
    static let sidebarSelectedEdge = ColorToken("sidebar-selected-edge", light: "#767676", dark: "#8f8f8f")
    /// Translucent soft fills for `.soft` buttons, ghost hovers and interactive highlights.
    static let softFill = ColorToken("soft-fill", light: "#0d0d0d", dark: "#ffffff", lightAlpha: 0.08, darkAlpha: 0.12)
    static let softFillHover = ColorToken(
        "soft-fill-hover", light: "#0d0d0d", dark: "#ffffff", lightAlpha: 0.12, darkAlpha: 0.16)
    static let softFillActive = ColorToken(
        "soft-fill-active", light: "#0d0d0d", dark: "#ffffff", lightAlpha: 0.16, darkAlpha: 0.20)
    /// Recessed track and elevated thumb for segmented pill tabs (`PillTabs`).
    static let segmentedTrack = ColorToken("segmented-track", light: "#ededed", dark: "#0d0d0d")
    static let segmentedThumb = ColorToken("segmented-thumb", light: "#ffffff", dark: "#303030")
    /// Code block ground (`CodePreview`).
    static let codeBackground = ColorToken("code-background", light: "#fcfcfc", dark: "#101010")

    // Lines. Translucent hairlines adapt to any surface; under Increase Contrast they reach 3:1 on every ground.
    static let separator = ColorToken(
        "separator", light: "#0d0d0d", dark: "#ffffff", lightAlpha: 0.06, darkAlpha: 0.08,
        increasedContrast: (light: "#5d5d5d", dark: "#9f9f9f"))
    static let border = ColorToken(
        "border", light: "#0d0d0d", dark: "#ffffff", lightAlpha: 0.16, darkAlpha: 0.25,
        increasedContrast: (light: "#5d5d5d", dark: "#9f9f9f"))
    static let borderStrong = ColorToken("border-strong", light: "#767676", dark: "#9f9f9f")
    /// The quiet hairline shared by elevated cards and trays.
    static let edge = ColorToken(
        "edge", light: "#0d0d0d", dark: "#ffffff", lightAlpha: 0.10, darkAlpha: 0.12,
        increasedContrast: (light: "#5d5d5d", dark: "#9f9f9f"))
    /// The 3:1 outline for controls that need a distinct boundary on every ground.
    static let controlEdge = ColorToken("control-edge", light: "#767676", dark: "#9f9f9f")

    // Text. Under Increase Contrast, muted ink takes ink-body's values, and disabled ink the lines' values.
    static let ink = ColorToken("ink", light: "#0d0d0d", dark: "#ffffff")
    static let inkBody = ColorToken("ink-body", light: "#212121", dark: "#ededed")
    static let inkMuted = ColorToken(
        "ink-muted", light: "#5d5d5d", dark: "#afafaf", increasedContrast: (light: "#212121", dark: "#ededed"))
    static let inkSubdued = ColorToken(
        "ink-subdued", light: "#5d5d5d", dark: "#afafaf", increasedContrast: (light: "#212121", dark: "#ededed"))
    static let inkDisabled = ColorToken(
        "ink-disabled", light: "#767676", dark: "#8f8f8f", increasedContrast: (light: "#5d5d5d", dark: "#9f9f9f"))
    static let inkOnBanner = ColorToken("ink-on-banner", light: "#ffffff", dark: "#ffffff")

    // Accent: restrained modern blue for focus, selection and interactive links (green stays reserved for success).
    static let accent = ColorToken("accent", light: "#0169cc", dark: "#0285ff")
    static let accentHover = ColorToken("accent-hover", light: "#004f99", dark: "#339cff")
    static let inkOnAccent = ColorToken("ink-on-accent", light: "#ffffff", dark: "#0d0d0d")
    static let accentText = ColorToken("accent-text", light: "#004f99", dark: "#66b5ff")
    static let accentSoft = ColorToken("accent-soft", light: "#e5f3ff", dark: "#00284d")
    static let focusRing = ColorToken("focus-ring", light: "#0169cc", dark: "#0285ff")
    /// High-contrast monochrome primary CTA: near-black in light, soft white in dark.
    static let highlight = ColorToken("highlight", light: "#181818", dark: "#f3f3f3")
    static let highlightHover = ColorToken("highlight-hover", light: "#303030", dark: "#ededed")
    static let highlightActive = ColorToken("highlight-active", light: "#414141", dark: "#dcdcdc")
    static let inkOnHighlight = ColorToken("ink-on-highlight", light: "#ffffff", dark: "#0d0d0d")

    // Toast and charts.
    static let toast = ColorToken("toast", light: "#181818", dark: "#303030")
    static let inkOnToast = ColorToken("ink-on-toast", light: "#ffffff", dark: "#ffffff")
    static let toastAction = ColorToken("toast-action", light: "#66b5ff", dark: "#66b5ff")
    static let chart1 = ColorToken("chart-1", light: "#0169cc", dark: "#0285ff")
    static let chart2 = ColorToken("chart-2", light: "#6b3ab4", dark: "#ad7bf9")
    static let chart3 = ColorToken("chart-3", light: "#00692a", dark: "#40c977")
    static let chart4 = ColorToken("chart-4", light: "#923b0f", dark: "#ff8549")
    static let chart5 = ColorToken("chart-5", light: "#db2777", dark: "#f472b6")
    /// Reserved for AI output (Apps SDK UI Discovery purple).
    static let ai = ColorToken("ai", light: "#6b3ab4", dark: "#ad7bf9")
    static let chartMuted = ColorToken("chart-muted", light: "#cdcdcd", dark: "#414141")
    static let chartGrid = ColorToken("chart-grid", light: "#ededed", dark: "#303030")

    // Status: each with a soft ground. Green is strictly reserved for `success`.
    static let success = ColorToken("success", light: "#00692a", dark: "#40c977")
    static let successSoft = ColorToken("success-soft", light: "#d9f4e4", dark: "#003716")
    static let danger = ColorToken("danger", light: "#ba2623", dark: "#ff6764")
    static let inkOnDanger = ColorToken("ink-on-danger", light: "#ffffff", dark: "#0d0d0d")
    static let dangerSoft = ColorToken("danger-soft", light: "#fff0f0", dark: "#4d100e")
    static let warning = ColorToken("warning", light: "#923b0f", dark: "#ff8549")
    static let warningSoft = ColorToken("warning-soft", light: "#ffe7d9", dark: "#4a2206")
    static let info = ColorToken("info", light: "#004f99", dark: "#66b5ff")
    static let infoSoft = ColorToken("info-soft", light: "#e5f3ff", dark: "#00284d")

    // Screen tiles: cohesive monochrome neutral surfaces, each keeping high contrast against `ink` (`tileGlyphToken`).
    static let tileToday = ColorToken("tile-today", light: "#ededed", dark: "#2c2c2c")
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
    static let washPeach = ColorToken("wash-peach", light: "#fcfbfa", dark: "#2d2b2a")
    static let washButter = ColorToken("wash-butter", light: "#fcfcfa", dark: "#2d2d2a")
    static let washLilac = ColorToken("wash-lilac", light: "#fbfbfd", dark: "#2b2b2e")
    static let washMint = ColorToken("wash-mint", light: "#fafcfb", dark: "#2a2d2c")
    static let washSky = ColorToken("wash-sky", light: "#fafbfc", dark: "#2a2c2e")
    static let washRose = ColorToken("wash-rose", light: "#fcfafb", dark: "#2e2b2c")
    static let washCobalt = ColorToken("wash-cobalt", light: "#0169cc", dark: "#0285ff")

    /// Every role, so tests can check both schemes and every contrast pair.
    static let all: [ColorToken] = [
        .surface, .surfaceRaised, .surfaceMuted, .fill, .fillStrong, .controlSelected, .surfaceOverlay, .field,
        .scrim, .banner, .surfaceDisabled, .sidebar, .sidebarSelected, .sidebarSelectedEdge, .softFill,
        .softFillHover, .softFillActive, .segmentedTrack, .segmentedThumb, .codeBackground, .separator, .border,
        .borderStrong, .edge, .controlEdge, .ink, .inkBody, .inkMuted, .inkSubdued, .inkDisabled, .inkOnBanner,
        .accent, .accentHover, .inkOnAccent, .accentText, .accentSoft, .focusRing, .highlight, .highlightHover,
        .highlightActive, .inkOnHighlight, .toast, .inkOnToast, .toastAction, .chart1, .chart2, .chart3, .chart4,
        .chart5, .ai, .chartMuted, .chartGrid, .success, .successSoft, .danger, .inkOnDanger, .dangerSoft, .warning,
        .warningSoft, .info, .infoSoft, .tileToday, .tileProjects, .tileOpenLoops, .tileNotes, .tileCalendar,
        .tileAssistant, .tileFeed, .tileMail, .tileReminders, .washPeach, .washButter, .washLilac, .washMint,
        .washSky, .washRose, .washCobalt,
    ]
}
