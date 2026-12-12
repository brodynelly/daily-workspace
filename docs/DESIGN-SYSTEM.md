# Design system

Daily Workspace has two visual systems, each in one place:

- **The main window** follows an OpenAI-UI-Guidelines-inspired minimalist design: airy neutral surfaces (`#f9f9f9`
  light, `#212121` dark), elevated cards with whisper-quiet 1 pt hairlines and soft ambient depth, high-contrast
  monochrome primary CTAs, a restrained blue interactive accent, monochrome outlined sidebar iconography, neutralized
  architectural washes, and clean pills and tags. Apple's system face carries titles and body text, with the
  monospaced system face for identities. The six tones pair a colour with a shape. Its tokens live in `Shared/Theme`,
  its components in `Shared/Components` and `Shared/Shell`.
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
| `ColorToken` / `Theme` | Every colour role with its light and dark values (Apps SDK UI neutral surfaces, translucent hairlines `separator`/`edge`/`border`, `softFill`/`softFillHover`/`softFillActive`, `highlight`/`highlightHover`/`highlightActive`, `segmentedTrack`/`segmentedThumb`, `codeBackground`). Read colours as `Theme.ink`, `Theme.surface`, `Theme.accent`. Read status colours through `Tone`, so each state keeps its shape mark. |
| `TextRole` | Apps SDK UI type roles: `metric` 28/34, `pageTitle` 24/28, `sectionTitle` 16/24, `wordmark` 15/20, `bodyStrong` 14/20 semibold, `body` 14/20 regular, `label` 14/20 medium, `bodySmall` 12/18, `caption` 11/14 regular, `overline` 11/14 semibold in Apple's system face; `mono` 12/18 and `monoCaption` 11/14 in its monospaced face. Apply with `.textRole(_:)`, or `.font(TextRole.x.font)` where the line box would get in the way. |
| `IconRole` | SF Symbol sizes matched to adjacent text: `disclosure` 10, `caption` 11, `inline` 13, `control` 15, `leading` 16, `emptyState` 28 light. Apply with `.iconRole(_:)`. |
| `Space`, `Radius`, `Metrics` | The 4 pt rhythm; Apps SDK UI radii (`xs` 4 for square badges, `sm` 6 for key caps, `md` 8 for rows, fields and rounded buttons, `lg` 12 for callouts and nested cards, `card` 16 for primary cards and trays, `xl` 24 for composers, `full` 9999 for pills); control heights (22/28/32/36); 1 pt translucent hairlines; generous page padding (`24, 32, 32, 32`); 36 pt sidebar rows; sheet widths (480/640/720). |
| `Motion` | `stateChange` (150 ms), `entrance` (220 ms `--cubic-enter`) and `move` (220 ms `--cubic-move` for sliding thumbs), all instant under Reduce Motion. |
| `Surfaces.swift` | The one rounded surface: `.surface(fill, edge:, radius:, lineWidth:)`, plus `.mutedSurface()`, `.fieldSurface(focused:enabled:hovered:invalid:)` (`Theme.border` unfocused, `Theme.borderStrong` hovered, 1.5 pt `Theme.focusRing` focused, `Theme.danger` invalid), 4-tier `Elevation` (`.elevation(.e100 … .e400)`), the shared elevated card (`.cardSurface()`, `PlaygroundCardShape` with `Radius.card`, 1 pt `Theme.edge` hairline and `Elevation.e200` shadow, and `.cardContainer(inset:)`), `.viewEntrance()` and `WorkspaceCanvas`. |

Colour rules worth repeating: the restrained blue `accent` (`#0169cc` light, `#0285ff` dark) means Brody acts (focus,
selection and interactive links); the high-contrast monochrome `highlight` (`#181818` light, `#f3f3f3` dark, with
`highlightHover` and `highlightActive`) is the one primary CTA of a view, always paired with `inkOnHighlight`
(`#ffffff` light, `#0d0d0d` dark); runtime activity is `info`; green (`success`) stays strictly reserved for verified
or authorised states, never for "done"; text in the accent on a selected ground uses `accentText`, which keeps 4.5:1
in both appearances. Cards outline in translucent `edge`; controls that need a distinct 3:1 boundary outline in
`controlEdge`. Screen tile tokens (`tileToday` … `tileReminders`) are cohesive monochrome neutral surfaces paired with
`ink`.

## Components

| Need | Use | File |
| --- | --- | --- |
| A screen | `Page { PageHeader(…); … }` | `PageHeader.swift` |
| A section | `Panel(title, description:, variant: .card / .subpanel / .plain)` (`.card` includes the heading), `SectionHeading`, `Tray`, `.groupedSurface()` | `Panel.swift` |
| A list of records | `RecordList(variant: .rows / .cards) { RecordRow(title:meta:action:leading:trailing:) }` | `Records.swift` |
| Numbers and facts | `StatGrid`, `StatTile`, `Facts`, `FactRow` | `Stats.swift` |
| Status | `StatusBadge(text, tone:, pill:)` (borderless soft tinted capsule or `Radius.xs` badge with `ToneMark`), `ToneMark`, `Tag` (borderless neutral `Theme.fill` capsule), `Kbd` (flat keycap with `Theme.border` hairline), `ShortId` | `StatusBadge.swift`, `Tone.swift`, `ShortId.swift` |
| Feedback | `Callout(tone:)` (`Radius.lg`, 14 pt body), `ReasonNote(_, tone:, next:)`, `NextStepNote`, `EmptyState` (top-leading with 32 × 32 soft rounded icon badge), `StreamingDots` | `Feedback.swift` |
| Buttons | `.buttonStyle(.primary / .soft / .secondary / .quiet / .danger / .text)`, `.workspace(_, size:, pill:)`; pill (`Capsule`) push buttons by default (`pill: false` for `Radius.md`), `.primary` (`highlight`/`highlightHover`/`highlightActive`) and `.danger` solid without borders or shadows, `.soft` borderless soft secondary (`softFill`/`softFillHover`/`softFillActive`), `.secondary` outline without shadow, `.quiet` ghost hover pill (`softFill`), `.text` underline-on-hover link; `RowIconButton` for icon-only; `SegmentedControl`; `.toggleStyle(.quiet)` | `Buttons.swift`, `IconButton.swift`, `Fields.swift` |
| Text input | `BoxedTextField`, `SearchField`, `TextArea`, `.fieldChrome(focused:)` for a custom `TextField`; wrap in `LabeledField(label, hint:)` | `BoxedTextField.swift`, `Fields.swift`, `TextArea.swift`, `FormFields.swift` |
| Read-only text as stored | `CodePreview(text:)` (`Theme.codeBackground` + 1 pt `Theme.edge`, `Radius.md`) | `TextArea.swift` |
| A sheet | `FormSheet(title, description:, width: .form / .review / .comparison) { …; FormFooter { Cancel; Primary } }` | `FormSheet.swift` |
| Wrapping chips | `ChipFlow` | `ChipFlow.swift` |
| Permissions and the vault | `PermissionPrompt`, `PermissionEmptyState`, `VaultStatusView`, `SettingsRow` | |
| Architectural washes | `Wash` (`.peach`, `.butter`, `.lilac`, `.mint`, `.sky`, `.rose` neutralized to barely-there near-neutral tints; `Wash.cobalt` for the blue accent), `.washCard(_:)`, `Wash.stable(for:)`, `Wash.ordered(_:)`; `KnowledgeCard`, `KnowledgeCardGroup` | `Theme/Washes.swift`, `Features/Projects/KnowledgeCards.swift` |
| A screen's wash | `AppSection.wash` (subtle near-neutral architectural tint per screen); `Panel(…, wash:)`, `Tray(wash:)` and `.cardContainer(fill:)` draw a section on a wash | `Theme/Washes.swift`, `Panel.swift`, `Surfaces.swift` |
| Tabs for a screen's own views | `PillTabs(options:selection:title:)` (Apps SDK UI recessed `Theme.segmentedTrack` pill track with `Elevation.e100` sliding `Theme.segmentedThumb` via `Motion.move`, focus ring only when chosen and focused) | `PillTabs.swift` |
| Window chrome | `WorkspaceSidebar` (minimal `SidebarBrand`, nine 36 pt screen rows with `Radius.md`, 16 pt monochrome outlined SF Symbols, `Theme.sidebarSelected` pill with `Theme.separator` hairline — subtle light shadow, flat in dark — borderless `Theme.softFill` hover pill, Settings and Debug Log, quiet `StatusLine` vault capsule with `Theme.edge`; Up and Down move between screens), `SidebarTile`, `StatusLine`; the toolbar's `GoToField` (`Theme.surfaceRaised` + hairline with hover polish and `monoCaption` shortcut hint) | `Shell/WorkspaceSidebar.swift`, `Shell/WorkspaceToolbar.swift` |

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
   Empty, loading, unavailable and no-match states use `QuickPanelListEmptyView`, built on the shared
   `QuickPanelEmptyState` (hero symbol, `.title` title in `PascalInk.title`, `.subtitle` message, optional actions),
   and stay distinct from one another.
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
| `PascalInk` | Frosted palette: surfaces (`overlay` over the `.hudWindow` glass, `overlayOpaque`, `footerBar`, `pane`, `header`, `titleBox` for popovers, `selection` 10 %, `hover` 6 %, `activePill`, `scrim`), hairlines (`separator`, `activeRule`, `idleRule`, `subtleRule`), the four text tiers and signals with soft grounds. `QuickPanelPascalSkin.Ink` is an alias. |
| `PanelText`, `PanelIcon` | The type scale and symbol sizes above (`.panelText`, `.panelIcon` in `QuickPanelFont.swift`; `PanelText.font(preferred:)` and `.nsFont()` for attributed and AppKit text). |
| `PascalMetrics` | `panelSize` 880 × 560 at Default; radii panel 16, modal 12, card 10, row 8, control 6, tag 5, key cap 4; `topBarHeight` 52, `footerHeight` 40, `rowHeight` 36, `sectionHeight` 30; insets `listInset` 8, `edgeInset` 16, `rowPadding` 10, `rowSpacing` 10, `cardSpacing` 10; `menuRowHeight` 32, `tagHeight` 18, `keycapSize` 20, `controlSize` 24; `0.14 s` / `0.16 s` ease-out motion. |
| `PascalPane` / `QuickPanelFrameBox` / `QuickPanelMonitorBox` | Translucent `10 pt` rounded frosted cards with `0.5 pt` hairline rules. |
| `QuickPanelStatusDot`, `QuickPanelBadgePill`, `QuickPanelSectionHeader`, `QuickPanelCircleButton`, `QuickPanelKeyCaps`, `QuickPanelHairline`, `.pascalSelection` | Status dots, SF Pro tags, quiet section labels, 24 pt rounded icon buttons, per-key square key caps (`⇧⌘P` → ⇧ ⌘ P), hairline separators and `8 pt` rounded selection highlights. |
| `QuickPanelEmptyState`, `QuickPanelSearchLine` | The shared empty-state stack (hero symbol, title, message, caller-owned actions) and the display-only search text with its caret; the owning page keeps keyboard handling and the accessible label. |
| `QuickPanelMeter`, `QuickPanelAreaGraph`, `QuickPanelSparkGraph` | Frosted capsule progress meters and rounded gradient area and bar sparkline graphs (`QuickPanelMonitorViews.swift`). |

## OpenAI UI Guidelines overhaul (2026-12-06)

The main window was refined to follow the OpenAI UI Guidelines — a calm, minimalist, ChatGPT-desktop-inspired surface
language while keeping the Quick Panel unchanged:

- **Minimalist neutral foundation**: airy neutral canvas (`surface` `#f9f9f9` light / `#212121` dark), pure white /
  charcoal elevated cards and fields (`surfaceRaised` `#ffffff` / `#2a2a2a`), soft neutral sidebar (`sidebar` `#f3f3f3`
  / `#171717`), subtle hairlines (`separator`, `edge`, `border`), and high-legibility monochrome inks (`ink`, `inkBody`,
  `inkMuted`).
- **High-contrast primary CTAs & restrained blue accent**: `highlight` / `inkOnHighlight` use crisp monochrome pills
  (`#0d0d0d`/`#ffffff` light, `#ffffff`/`#0d0d0d` dark); `accent` uses a calm modern blue (`#0066cc` light, `#60a5fa`
  dark) while `success` stays strictly reserved for verified/authorised states.
- **Monochrome outlined sidebar iconography**: `SidebarTile` renders 16 pt monochrome outlined SF Symbols
  (`.iconRole(.leading)`) instead of filled coloured squares, paired with a minimal `SidebarBrand`, a soft
  `Theme.sidebarSelected` pill with `Theme.separator` hairline and subtle ambient shadow on the active row, borderless
  `Theme.fill` hover pills, and a quiet `StatusLine` capsule.
- **Neutralized architectural washes & soft ambient depth**: `washPeach`…`washRose` are barely-there near-neutral tints
  so cards and text areas never look like pastel stickers; `PlaygroundCardShape` adds a `colorScheme`-aware ambient
  macOS shadow behind a 1 pt `Theme.edge` hairline; `Radius` (`sm` 6, `md` 10, `lg` 14, `xl` 24) and generous
  `Metrics.pagePadding` (`24, 32, 32, 32`) give pages breathing room.
- **Clean pills, buttons and tags**: solid `.primary`/`.danger` buttons without harsh `controlEdge` outlines,
  `.secondary` with `Theme.border` hairline and soft shadow, `StatusBadge` with a 0.5 pt tinted hairline, `Tag` as a
  clean neutral capsule (no dashed wireframe), flat `Kbd` keycaps, and segmented `PillTabs`.

## Playground migration (2026-12-05)

The main window moved from the Mantine/Luuna palette to Playground, chosen from five mockup directions. What
changed, so a later pass knows what is deliberate:

- Tokens: every colour role was re-valued (lavender page, white raised fill, ink lines), and `sidebar`,
  `sidebarSelected`, `sidebarSelectedEdge`, `edge`, `controlEdge`, `highlight`, `inkOnHighlight` and the nine
  screen tiles were added. `DesignSystemTests` and `PlaygroundThemeTests` check AA text, 3:1 control edges and
  tile glyphs in both appearances.
- The sidebar is no longer a native source list: it is a custom rail so the current screen can be a card with its
  tile tipped. It keeps `AppSection` order (⌘1…⌘9 match), the selected trait for VoiceOver, a focus ring on the
  current row and Up/Down while it has keyboard focus.
- `.card` panels, `Tray`, Today's sections, the Open Loops/Reminders list, the Calendar week and the board's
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
