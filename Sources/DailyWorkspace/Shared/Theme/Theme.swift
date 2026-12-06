import AppKit
import SwiftUI

/// The colour roles as SwiftUI colours: `Theme.ink`, `Theme.surface`, `Theme.accent`.
/// Each follows the macOS appearance (light by default, dark when the window is dark).
/// Values and rules: `docs/DESIGN-SYSTEM.md`; hex lives in `ColorToken`.
enum Theme {
    // Surfaces.
    static let surface = ColorToken.surface.color
    static let surfaceRaised = ColorToken.surfaceRaised.color
    static let surfaceMuted = ColorToken.surfaceMuted.color
    static let fill = ColorToken.fill.color
    static let fillStrong = ColorToken.fillStrong.color
    static let controlSelected = ColorToken.controlSelected.color
    static let surfaceOverlay = ColorToken.surfaceOverlay.color
    static let field = ColorToken.field.color
    static let scrim = ColorToken.scrim.color
    static let banner = ColorToken.banner.color
    static let surfaceDisabled = ColorToken.surfaceDisabled.color
    static let sidebar = ColorToken.sidebar.color
    static let sidebarSelected = ColorToken.sidebarSelected.color
    static let sidebarSelectedEdge = ColorToken.sidebarSelectedEdge.color
    static let softFill = ColorToken.softFill.color
    static let softFillHover = ColorToken.softFillHover.color
    static let softFillActive = ColorToken.softFillActive.color
    static let segmentedTrack = ColorToken.segmentedTrack.color
    static let segmentedThumb = ColorToken.segmentedThumb.color
    static let codeBackground = ColorToken.codeBackground.color

    // Lines: separator for hairlines, border for decorative edges, borderStrong for 3:1 control edges.
    static let separator = ColorToken.separator.color
    static let border = ColorToken.border.color
    static let borderStrong = ColorToken.borderStrong.color
    /// The quiet hairline outline of elevated cards and trays.
    static let edge = ColorToken.edge.color
    /// The 3:1 outline of controls that need a distinct boundary on every ground.
    static let controlEdge = ColorToken.controlEdge.color

    // Text.
    static let ink = ColorToken.ink.color
    static let inkBody = ColorToken.inkBody.color
    static let inkMuted = ColorToken.inkMuted.color
    static let inkSubdued = ColorToken.inkSubdued.color
    static let inkDisabled = ColorToken.inkDisabled.color
    static let inkOnBanner = ColorToken.inkOnBanner.color

    // Accent: primary actions, the next step, focus and selection. Never runtime activity (that is `info`).
    static let accent = ColorToken.accent.color
    static let accentHover = ColorToken.accentHover.color
    static let inkOnAccent = ColorToken.inkOnAccent.color
    static let accentText = ColorToken.accentText.color
    static let accentSoft = ColorToken.accentSoft.color
    static let focusRing = ColorToken.focusRing.color
    /// `accentText` for AppKit drawing (links and the editor caret): readable on the surface in both schemes.
    static let accentTextNSColor = ColorToken.accentText.nsColor
    /// High-contrast monochrome fill for the one primary button of a view, paired with `inkOnHighlight`.
    static let highlight = ColorToken.highlight.color
    static let highlightHover = ColorToken.highlightHover.color
    static let highlightActive = ColorToken.highlightActive.color
    static let inkOnHighlight = ColorToken.inkOnHighlight.color

    // Toast, charts and AI output.
    static let toast = ColorToken.toast.color
    static let inkOnToast = ColorToken.inkOnToast.color
    static let toastAction = ColorToken.toastAction.color
    static let chart1 = ColorToken.chart1.color
    static let chart2 = ColorToken.chart2.color
    static let chart3 = ColorToken.chart3.color
    static let chart4 = ColorToken.chart4.color
    static let chart5 = ColorToken.chart5.color
    static let ai = ColorToken.ai.color
    static let chartMuted = ColorToken.chartMuted.color
    static let chartGrid = ColorToken.chartGrid.color

    // Status. Read these through `Tone`, not directly, so every state keeps its shape mark.
    static let success = ColorToken.success.color
    static let successSoft = ColorToken.successSoft.color
    static let danger = ColorToken.danger.color
    static let inkOnDanger = ColorToken.inkOnDanger.color
    static let dangerSoft = ColorToken.dangerSoft.color
    static let warning = ColorToken.warning.color
    static let warningSoft = ColorToken.warningSoft.color
    static let info = ColorToken.info.color
    static let infoSoft = ColorToken.infoSoft.color
}

/// Main-window radii (Apps SDK UI scale). Badges use `xs` (4), key caps `sm` (6), rows, fields and rounded
/// buttons `md` (8), callouts and nested cards `lg` (12), primary cards `card` (16), composers `xl` (24).
enum Radius {
    static let xs: CGFloat = 4
    static let sm: CGFloat = 6
    static let md: CGFloat = 8
    static let lg: CGFloat = 12
    static let card: CGFloat = 16
    static let xl: CGFloat = 24
    static let full: CGFloat = 9999
}

/// Spacing (tokens-scale.css): the 4 pt layout rhythm (`s1` = 4 … `s12` = 48, plus half steps),
/// and Mantine's `xs`…`xl` (10, 12, 16, 20, 32).
enum Space {
    static let sHalf: CGFloat = 2
    static let s1: CGFloat = 4
    static let s1Half: CGFloat = 6
    static let s2: CGFloat = 8
    static let s2Half: CGFloat = 10
    static let s3: CGFloat = 12
    static let s4: CGFloat = 16
    static let s5: CGFloat = 20
    static let s6: CGFloat = 24
    static let s8: CGFloat = 32
    static let s12: CGFloat = 48

    static let xs: CGFloat = 10
    static let sm: CGFloat = 12
    static let md: CGFloat = 16
    static let lg: CGFloat = 20
    static let xl: CGFloat = 32
}

/// Control, layout and component sizes, on the macOS scale.
enum Metrics {
    /// Heights of the app's own controls (fields, toggles, rows of key caps): small, regular, large. Push
    /// buttons are native (`WorkspaceButtonStyle`) and take their height from the control size.
    static let controlSm: CGFloat = 22
    static let controlMd: CGFloat = 28
    static let controlLg: CGFloat = 32
    static let controlXl: CGFloat = 36

    /// The sidebar column: its minimum, ideal and maximum widths.
    static let sidebarMinWidth: CGFloat = 196
    static let sidebarIdealWidth: CGFloat = 232
    static let sidebarMaxWidth: CGFloat = 300
    /// The detail column never gets narrower than this, so a page keeps one usable column.
    static let detailMinWidth: CGFloat = 360
    /// Below this window width the sidebar makes room for the AI inspector (it hides while the inspector is open).
    static let threeColumnWidth: CGFloat = 1100
    /// The AI inspector column: its minimum, ideal and maximum widths.
    static let inspectorMinWidth: CGFloat = 280
    static let inspectorIdealWidth: CGFloat = 340
    static let inspectorMaxWidth: CGFloat = 460
    /// A rail or list column inside a screen (the Calendar month rail and its popover, the Projects list). Not the
    /// window's sidebar (`sidebarMinWidth`…`sidebarMaxWidth`).
    static let sidebarWidth: CGFloat = 240
    /// The centred page column (`Page(width: .regular)`).
    static let contentMaxWidth: CGFloat = 1080
    /// Reading content (`Page(width: .reading)`): an Assistant transcript, a note's text.
    static let readingWidth: CGFloat = 720
    /// Generous page padding inside the detail column for calm breathing room.
    static let pagePadding = EdgeInsets(top: Space.s6, leading: Space.s8, bottom: Space.s8, trailing: Space.s8)
    /// Readable width for a sentence of secondary text.
    static let measure: CGFloat = 560
    /// The toolbar's "Go to…" field: its width, and its shorter width (`ToolbarFit.wide`, `.regular`).
    static let goToFieldWidth: CGFloat = 240
    static let goToFieldCompactWidth: CGFloat = 170
    /// The traffic lights and the sidebar toggle, which take the toolbar's leading edge while the sidebar is
    /// hidden.
    static let toolbarLeadingChrome: CGFloat = 150
    /// The toolbar's room (right of the sidebar) at which `ToolbarFit` gives way: below `toolbarWideRoom` the Go
    /// to… field shortens, below `toolbarRegularRoom` it becomes an icon, below `toolbarCompactRoom` the screen's
    /// actions fold into a More menu. Ask AI and Capture always stay.
    static let toolbarWideRoom: CGFloat = 900
    static let toolbarRegularRoom: CGFloat = 760
    static let toolbarCompactRoom: CGFloat = 560

    static let borderWidth: CGFloat = 1
    /// The main-window hairline width for cards and controls.
    static let edgeWidth: CGFloat = 1
    /// Soft ambient shadows replace hard offset shadows, so layout offsets stay at zero.
    static let shadowOffset: CGFloat = 0
    static let shadowOffsetSmall: CGFloat = 0
    /// A sidebar screen tile and its glyph.
    static let tileSize: CGFloat = 26
    static let tileGlyph: CGFloat = 14
    /// A sidebar row height (`controlXl` = 36 pt) and legacy shadow offset (zero).
    static let sidebarRowHeight: CGFloat = 36
    static let sidebarRowShadow: CGFloat = 0
    static let ruleWidth: CGFloat = 3
    static let markSize: CGFloat = 8
    static let markStroke: CGFloat = 2
    static let iconSize: CGFloat = 16
    static let rowHeight: CGFloat = 36
    static let badgeHeight: CGFloat = 20
    static let kbdSize: CGFloat = 18
    static let factsTerm: CGFloat = 140
    static let emptyDescriptionMax: CGFloat = 480
    /// Sheet widths (`FormSheet.Width`): a short form, a review with editable fields, a side-by-side comparison.
    static let sheetFormWidth: CGFloat = 480
    static let sheetReviewWidth: CGFloat = 640
    static let sheetComparisonWidth: CGFloat = 720
    /// The Settings dialog: a floating sheet over the current screen.
    static let settingsDialogWidth: CGFloat = 820
    static let settingsDialogHeight: CGFloat = 640
}

/// Durations and easings (Apps SDK UI motion curves). Only functional motion: state colour changes, sliding
/// thumbs and the view-change fade. Every animation is instant under Reduce Motion.
enum Motion {
    static let micro: Double = 0.15
    static let standard: Double = 0.22

    /// `--ease-standard`, for state changes.
    static func standardEase(_ duration: Double) -> Animation { .timingCurve(0.2, 0, 0, 1, duration: duration) }
    /// `--cubic-enter`, for entrances.
    static func easeOut(_ duration: Double) -> Animation { .timingCurve(0.19, 1, 0.22, 1, duration: duration) }
    /// `--cubic-move`, for sliding indicators (e.g. `PillTabs` thumb).
    static func moveEase(_ duration: Double) -> Animation { .timingCurve(0.65, 0, 0.35, 1, duration: duration) }

    /// A state change (`--duration-micro`), or nil under Reduce Motion.
    static func stateChange(reduceMotion: Bool) -> Animation? { reduceMotion ? nil : standardEase(micro) }
    /// A view entering (`--duration-standard`, ease-out), or nil under Reduce Motion.
    static func entrance(reduceMotion: Bool) -> Animation? { reduceMotion ? nil : easeOut(standard) }
    /// A sliding indicator move (`--duration-standard`, cubic-move), or nil under Reduce Motion.
    static func move(reduceMotion: Bool) -> Animation? { reduceMotion ? nil : moveEase(standard) }
}
