# Design system

Daily Workspace has two visual systems, each in one place:

- **The main window** uses Playground: a lavender page with white cards, 2 pt ink outlines and hard offset shadows
  (no blur), one blue accent for selection and focus, one yellow highlight for the view's primary button, and a
  colour per screen on the sidebar rail's tiles. Type is Bricolage Grotesque for titles and counts, DM Sans for
  text and DM Mono for identities, all bundled under `Resources/Fonts` (SIL OFL 1.1). The six tones still pair a
  colour with a shape. Its tokens live in `Shared/Theme`, its components in `Shared/Components` and
  `Shared/Shell`.
- **The Quick Panel** is a Raycast-grade frosted popup: dark translucent HUD glass (`16 pt` continuous corners), a
  search-first top bar, one footer action bar, a single SF Pro type scale (`PanelText`) with SF Mono only for code,
  status dots with attention glow, and `0.14 s` ease-out transitions. Its tokens and frosted chrome live in
  `Features/QuickPanel/Skin/QuickPanelPascalTheme.swift`; see "Quick Panel" below.

A view never draws with literals. `DesignSystemTests.testMainWindowViewsUseTokensNotLiterals` fails on
`Color(red:)`, numeric `.font(.system(size:))`, numeric `RoundedRectangle(cornerRadius:)`, system text styles
(`.font(.body)`) and `.foregroundStyle(.secondary)` anywhere outside the theme files and the Quick Panel.

## Tokens (`Shared/Theme`)

| Token | What it holds |
| --- | --- |
| `ColorToken` / `Theme` | Every colour role with its light and dark hex. Read colours as `Theme.ink`, `Theme.surface`, `Theme.accent`. Read status colours through `Tone`, so each state keeps its shape mark. |
| `TextRole` | Type roles: `pageTitle` 26, `sectionTitle` 16, `metric` 28 and `wordmark` 15 in the display face; `bodyStrong`, `body`, `label` 13, `bodySmall` 12, `caption`, `overline` 11 in the text face; `mono` 12 and `monoCaption` 11 in DM Mono. Apply with `.textRole(_:)`, or `.font(TextRole.x.font)` where the line box would get in the way. A face that is not registered (`swift run`, most tests) falls back to the system font at the same size and weight. |
| `IconRole` | SF Symbol sizes matched to adjacent text: `disclosure` 10, `caption` 11, `inline` 13, `control` 15, `leading` 16, `emptyState` 28 light. Apply with `.iconRole(_:)`. |
| `Space`, `Radius`, `Metrics` | The 4 pt rhythm; Playground radii (`sm` 6 for chips, `md` 10 for rows, fields and buttons, `lg` 16 for cards); control heights (22/28/32); the 2 pt `edgeWidth`, the 4 pt card and 2 pt button `shadowOffset`s, the sidebar tile and row sizes; page padding; sheet widths (480/640/720). |
| `Motion` | `stateChange` and `entrance`, both instant under Reduce Motion. |
| `Surfaces.swift` | The one rounded surface: `.surface(fill, edge:, radius:, lineWidth:)`, plus `.mutedSurface()`, `.fieldSurface(focused:enabled:)`, the Playground card (`.cardSurface()`, `PlaygroundCardShape`, and `.cardContainer(inset:)` for a list or grid that brings its own insets), `.viewEntrance()` and `WorkspaceCanvas`. |

Colour rules worth repeating: the accent means Brody acts (the next step, focus, selection); the yellow
`highlight` is the one primary button of a view, always with `inkOnHighlight`; runtime activity is `info`; green
only for verified or authorised states, never for "done"; text in the accent on a selected ground uses
`accentText`, which keeps 4.5:1 in dark mode where `accent` does not. Cards outline in `edge` (ink, near-black in
dark); controls outline in `controlEdge`, which is lavender in dark so it keeps 3:1 on the dark grounds. Each
screen's tile colour (`tileToday` … `tileReminders`) belongs to that screen alone.

## Components

| Need | Use | File |
| --- | --- | --- |
| A screen | `Page { PageHeader(…); … }` | `PageHeader.swift` |
| A section | `Panel(title, description:, variant: .card / .subpanel / .plain)` (`.card` is a Playground card with the heading inside), `SectionHeading`, `Tray`, `.groupedSurface()` | `Panel.swift` |
| A list of records | `RecordList(variant: .rows / .cards) { RecordRow(title:meta:action:leading:trailing:) }` | `Records.swift` |
| Numbers and facts | `StatGrid`, `StatTile`, `Facts`, `FactRow` | `Stats.swift` |
| Status | `StatusBadge(text, tone:)`, `ToneMark`, `Tag`, `Kbd`, `ShortId` | `StatusBadge.swift`, `Tone.swift`, `ShortId.swift` |
| Feedback | `Callout(tone:)`, `ReasonNote(_, tone:, next:)`, `NextStepNote`, `EmptyState`, `StreamingDots` | `Feedback.swift` |
| Buttons | `.buttonStyle(.primary / .secondary / .quiet / .danger / .text)`, `.workspace(_, size:)`; primary, secondary and danger are Playground push buttons (`PlaygroundPushButtonStyle`: outline, 2 pt hard shadow, pressed drops onto it); quiet and text stay native; `RowIconButton` for icon-only; `SegmentedControl`; `.toggleStyle(.quiet)` | `Buttons.swift`, `IconButton.swift`, `Fields.swift` |
| Text input | `BoxedTextField`, `SearchField`, `TextArea`, `.fieldChrome(focused:)` for a custom `TextField`; wrap in `LabeledField(label, hint:)` | `BoxedTextField.swift`, `Fields.swift`, `TextArea.swift`, `FormFields.swift` |
| Read-only text as stored | `CodePreview(text:)` | `TextArea.swift` |
| A sheet | `FormSheet(title, description:, width: .form / .review / .comparison) { …; FormFooter { Cancel; Primary } }` | `FormSheet.swift` |
| Wrapping chips | `ChipFlow` | `ChipFlow.swift` |
| Permissions and the vault | `PermissionPrompt`, `PermissionEmptyState`, `VaultStatusView`, `SettingsRow` | |
| Colourful cards (Playroom) | `Wash` (`.peach`, `.butter`, `.lilac`, `.mint`, `.sky`, `.rose`; `Wash.cobalt` for the one loud ground), `.washCard(_:)`, `Wash.stable(for:)` for a name's colour, `Wash.ordered(_:)` for lanes; `KnowledgeCard`, `KnowledgeCardGroup` | `Theme/Washes.swift`, `Features/Projects/KnowledgeCards.swift` |
| A screen's own colour | `AppSection.wash` (the soft partner of its sidebar tile: Open Loops rose, Notes mint, Calendar peach, Assistant lilac, Feed sky, Mail peach, Reminders mint); `Panel(…, wash:)`, `Tray(wash:)` and `.cardContainer(fill:)` draw a section on a wash | `Theme/Washes.swift`, `Panel.swift`, `Surfaces.swift` |
| Tabs for a screen's own views | `PillTabs(options:selection:title:)` (cobalt pill for the chosen one) | `PillTabs.swift` |
| Window chrome | `WorkspaceSidebar` (the Playground rail: brand, nine screen rows with tiles, Settings, the vault capsule; Up and Down move between screens), `SidebarTile`, `StatusLine`; the toolbar's `GoToField` | `Shell/WorkspaceSidebar.swift`, `Shell/WorkspaceToolbar.swift` |

When a view needs a piece that two features would share, add it here rather than in a feature folder.

## Quick Panel (`QuickPanelPascalTheme.swift`)

The Quick Panel is a popup, not a page, and is measured against Raycast and the Claude command palette:

1. **Search is the header.** A borderless 18 pt search field sits in a 52 pt top bar with a hairline under it; there
   is no large page title. Where a screen has no search, the bar shows its title at 15 pt (`.title`).
2. **One footer action bar.** A 40 pt bar with a hairline above it: route tabs on the left (the Claude palette's
   All / Chats / Actions row), the selected row's actions (`Open ↵`) and `Actions ⌘K` on the right. Key hints live
   there, never inline in rows or in floating capsules over content.
3. **One type scale.** Text is sized only through `PanelText` roles with `.panelText(_:weight:)` and symbols only
   through `PanelIcon` with `.panelIcon(_:)`. Hierarchy comes from the four colour tiers (`title`, `primary`,
   `secondary`, `tertiary`) and weight, not from new sizes.
4. **SF Pro by default.** SF Mono (`.code`, `.codeSmall`) is for code, commands, terminal output, ids, hashes and
   numeric columns only. Tags, counts, badges, tabs and labels are SF Pro.
5. **Quiet structure.** Section labels are 11 pt semibold secondary text with a tertiary count, in sentence case.
   Cards are 10 pt rounded `pane` fills with a 0.5 pt `subtleRule`; one card never sits inside another.
6. **Signals keep their meaning.** Blue (`cyan`) running, coral attention, amber (`gold`) stale; a tag is the signal
   colour on its soft ground (`cyanSoft`, `coralSoft`, `goldSoft`). Green stays reserved (see the main window rules).
7. **Accessories are plain text unless they carry a signal.** A row's right side shows key caps and a tinted tag only
   for running, attention or stale; neutral statuses (idle, ended) and data (tab counts, costs, times) are plain
   `.callout` text. Rows reserve a 16 pt leading dot column only in lists where a dot can appear, so titles align.
   Empty, loading, unavailable and no-match states use `QuickPanelListEmptyView` (hero symbol, `.headline` title,
   `.subtitle` message) and stay distinct from one another.
8. **Popovers are action panels.** The ⌘K panel and the AI menus open bottom-trailing above the footer on an opaque
   `titleBox`, `modalCornerRadius`, with a search field, quiet group labels and `menuRowHeight` (32 pt) rows.
9. **Interface Size scales everything.** Raycast-style Default / Large / Larger (`QuickPanelInterfaceSize`, stored as
   `quickPanelZoom["interface"]`, chosen in the ⌘K panel's Appearance group) scales the window and every element
   together; ⌘+ / ⌘- / ⌘0 zoom one view on top.
10. **Motion fades.** Panels and pages appear with opacity only. An animated scale over a `ScrollView` leaves its
    AppKit scroll view a few points scrolled, which clips the first row; the static Interface Size scale is fine.

`QuickPanelDesignTokenTests` fails on a numeric font size anywhere in the Quick Panel outside the two theme files.
Review a change with `DW_SNAPSHOT_DIR=<abs dir> swift test --filter QuickPanelSnapshotTests` (every screen at Default
and Large; `DW_SNAPSHOT_FILTER=<name>` renders a subset).

| Role (`PanelText`) | Size, weight | Use |
| --- | --- | --- |
| `display` | 26 semibold, tabular | Hero numbers on stat tiles |
| `search` | 18 regular | The search field, the AI composer |
| `title` / `metric` | 15 semibold (metric tabular) | Headings in the top bar, detail and card headings; secondary numbers |
| `headline` / `body` | 14 semibold / regular | Row titles, list text, prose |
| `subtitle` | 13 regular | Row subtitles, secondary lines |
| `callout` | 12 regular | Accessories, metadata, footer and tab labels |
| `section` / `caption` | 11 semibold / regular | Section and tile labels; captions, hints, axis labels |
| `tag` / `keycap` | 11 medium | Status tags and count badges; key caps |
| `code` / `codeSmall` | 12 / 11 monospaced | Code, commands, paths in previews; ids and numeric columns |

`PanelIcon`: `micro` 9 (chevrons, glyphs in tags), `small` 11 (beside 11–12 pt text), `inline` 13 (beside body text,
in 24 pt buttons), `leading` 16 (search glass, row-leading symbols), `hero` 28 light (empty states).

Migrating an old literal: 20, 16, 15 → `.title`; 14.25, 14, 13.5 → `.body` (or `.headline`, or `weight:`);
13 → `.subtitle`; 12.5, 12 → `.callout`; 11.5, 11, 10.5 → `.caption`, `.section` or `.tag`; mono 12, 11.5 →
`.code`; mono 11 and below → `.codeSmall`; mono 19, 22 → `.display` or `.metric`.

| Piece | What it is |
| --- | --- |
| `PascalInk` | Frosted palette: surfaces (`overlay` over the `.hudWindow` glass, `overlayOpaque`, `footerBar`, `pane`, `header`, `titleBox` for popovers, `selection` 10 %, `hover` 6 %, `activePill`, `scrim`), hairlines (`separator`, `activeRule`, `idleRule`, `subtleRule`), the four text tiers plus older in-between names (`footer`, `inactiveTitle`, `meta`) and signals with soft grounds. `QuickPanelPascalSkin.Ink` is an alias. |
| `PanelText`, `PanelIcon` | The type scale and symbol sizes above (`.panelText`, `.panelIcon` in `QuickPanelFont.swift`; `PanelText.font(preferred:)` and `.nsFont()` for attributed and AppKit text). |
| `PascalMetrics` | `panelSize` 880 × 560 at Default; radii panel 16, modal 12, card 10, row 8, control 6, tag 5, key cap 4; `topBarHeight` 52, `footerHeight` 40, `rowHeight` 36, `sectionHeight` 30; insets `listInset` 8, `edgeInset` 16, `rowPadding` 10, `rowSpacing` 10, `cardSpacing` 10; `menuRowHeight` 32, `tagHeight` 18, `keycapSize` 20, `controlSize` 24; `0.14 s` / `0.16 s` ease-out motion. |
| `PascalPane` / `QuickPanelFrameBox` / `QuickPanelMonitorBox` | Translucent `10 pt` rounded frosted cards with `0.5 pt` hairline rules. |
| `QuickPanelStatusDot`, `QuickPanelBadgePill`, `QuickPanelSectionHeader`, `QuickPanelCircleButton`, `QuickPanelKeyCaps`, `QuickPanelHairline`, `.pascalSelection` | Status dots, SF Pro tags, quiet section labels, 24 pt rounded icon buttons, per-key square key caps (`⇧⌘P` → ⇧ ⌘ P), hairline separators and `8 pt` rounded selection highlights. |
| `QuickPanelMeter`, `QuickPanelAreaGraph`, `QuickPanelSparkGraph` | Frosted capsule progress meters and rounded gradient area and bar sparkline graphs (`QuickPanelMonitorViews.swift`). |

## Playground (2026-12-05)

The main window moved from the Mantine/Luuna palette to Playground, chosen from five mockup directions. What
changed, so a later pass knows what is deliberate:

- Tokens: every colour role was re-valued (lavender page, white raised fill, ink lines), and `sidebar`,
  `sidebarSelected`, `sidebarSelectedEdge`, `edge`, `controlEdge`, `highlight`, `inkOnHighlight` and the nine
  screen tiles were added. `DesignSystemTests` and `PlaygroundThemeTests` check AA text, 3:1 control edges and
  tile glyphs in both appearances.
- The sidebar is no longer a native source list: it is a custom rail so the current screen can be a card with its
  tile tipped. It keeps `AppSection` order (⌘1…⌘9 match), the selected trait for VoiceOver, a focus ring on the
  current row and Up/Down while it has keyboard focus.
- `.card` panels, `Tray`, Today's sections, the Open Loops/Mail/Reminders list, the Calendar week and the board's
  tickets are Playground cards; the board's lanes sit on the lavender fill.
- Batch 1 of the full migration (2026-12-05): Playroom washes on Today, the Projects list, board lanes and the
  Expertise, Prompts and Roots cards; Settings as a floating dialog; the toolbar on the page lavender.
- Kept native on purpose: Settings' grouped `Form`, segmented controls,
  pickers, menus, sheets' chrome, and the quiet and text buttons.

## Review notes (2026-11-26)

An Apple HIG pass over the main window (`accessibility.md`, `color.md`, `typography.md`, `layout.md`,
`designing-for-macos.md`, `sheets.md`, `sf-symbols.md`) found the system already strong: computed AA contrast for
every text role, shape plus colour for every state, Reduce Motion honoured, visible focus rings, 28 pt minimum
controls. Fixed in this pass:

- Settings tabs drew the selected title in `accent` on `accentSoft`: 2.69:1 in dark mode, below 4.5:1. Now
  `accentText`, 5.45:1 (`color.md` › Best practices: sufficient contrast in both appearances).
- Four sheets each drew their own title, width and footer; two used `.roundedBorder` fields, `.font(.body)` and
  Cancel on the left. All now use `FormSheet`, `LabeledField`, `TextArea` and `FormFooter` (Cancel, then the one
  primary action on the right, with Return and Escape bound).
- Fields, cards and selected rows drew more than twenty hand-rolled `RoundedRectangle` pairs, some without the
  continuous corner. All now go through `.surface(…)` so corners and edges match everywhere.
- Symbol sizes were literal (10, 11, 13, 15, 16, 28). Now `IconRole`, matched to the text beside them.
- Two unused views (`InfoBanner`, `TaskRow`) used system colours outside the palette and were removed.

Deliberately kept: Settings stays in the main window (owner decision in AGENTS.md); sentence-case button titles,
which are the app's convention throughout. Quick Panel was overhauled from the Pascal theme to the macOS Frosted
Panel design system (`frosted_panel.lua`).
