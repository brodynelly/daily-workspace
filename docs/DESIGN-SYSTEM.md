# Design system

Daily Workspace has two visual systems, each in one place:

- **The main window** follows Luuna's desktop design system (`docs/DESIGN-SYSTEM.md` in the Luuna repository):
  Mantine's default-theme colours in light and dark, the system font for text and Outfit for headings, six tones
  that pair a colour with a shape, hover by background only. Its tokens live in `Shared/Theme`, its components in
  `Shared/Components` and `Shared/Shell`.
- **The Quick Panel** uses the macOS Frosted Panel design system (`frosted_panel.lua`): translucent graphite HUD
  glass (`20 pt` continuous corner radius), SF Pro system typography with SF Mono badges/commands, pill search and
  floating mode dock, status dots with attention glow, and smooth `0.14 s` ease-out transitions. Its tokens and
  frosted chrome live in `Features/QuickPanel/Skin/QuickPanelPascalTheme.swift`.

A view never draws with literals. `DesignSystemTests.testMainWindowViewsUseTokensNotLiterals` fails on
`Color(red:)`, numeric `.font(.system(size:))`, numeric `RoundedRectangle(cornerRadius:)`, system text styles
(`.font(.body)`) and `.foregroundStyle(.secondary)` anywhere outside the theme files and the Quick Panel.

## Tokens (`Shared/Theme`)

| Token | What it holds |
| --- | --- |
| `ColorToken` / `Theme` | Every colour role with its light and dark hex. Read colours as `Theme.ink`, `Theme.surface`, `Theme.accent`. Read status colours through `Tone`, so each state keeps its shape mark. |
| `TextRole` | Type roles: `pageTitle`, `sectionTitle`, `metric`, `wordmark`, `bodyStrong`, `body`, `bodySmall`, `label`, `caption`, `overline`, `mono`, `monoCaption`. Apply with `.textRole(_:)`, or `.font(TextRole.x.font)` where the line box would get in the way. |
| `IconRole` | SF Symbol sizes matched to adjacent text: `disclosure` 10, `caption` 11, `inline` 13, `control` 15, `leading` 16, `emptyState` 28 light. Apply with `.iconRole(_:)`. |
| `Space`, `Radius`, `Metrics` | The 4 pt rhythm, Mantine radii, control heights (28/32/40), page padding, sheet widths (480/640/720). |
| `Motion` | `stateChange` and `entrance`, both instant under Reduce Motion. |
| `Surfaces.swift` | The one rounded surface: `.surface(fill, edge:, radius:)`, plus `.mutedSurface()`, `.fieldSurface(focused:enabled:)`, `.cardSurface()`, `.viewEntrance()` and `WorkspaceCanvas`. |

Colour rules worth repeating: the accent means Brody acts (primary action, the next step, focus, selection);
runtime activity is `info`; green only for verified or authorised states, never for "done"; text in the accent on
a selected ground uses `accentText`, which keeps 4.5:1 in dark mode where `accent` does not.

## Components

| Need | Use | File |
| --- | --- | --- |
| A screen | `Page { PageHeader(…); … }` | `PageHeader.swift` |
| A section | `Panel(title, description:, variant: .card / .subpanel / .plain)`, `SectionHeading`, `Tray` | `Panel.swift` |
| A list of records | `RecordList(variant: .rows / .cards) { RecordRow(title:meta:action:leading:trailing:) }` | `Records.swift` |
| Numbers and facts | `StatGrid`, `StatTile`, `Facts`, `FactRow` | `Stats.swift` |
| Status | `StatusBadge(text, tone:)`, `ToneMark`, `Tag`, `Kbd`, `ShortId` | `StatusBadge.swift`, `Tone.swift`, `ShortId.swift` |
| Feedback | `Callout(tone:)`, `ReasonNote(_, tone:, next:)`, `NextStepNote`, `EmptyState`, `StreamingDots` | `Feedback.swift` |
| Buttons | `.buttonStyle(.primary / .secondary / .quiet / .danger / .text)`, `.workspace(_, size:)`; `RowIconButton` for icon-only; `SegmentedControl`; `.toggleStyle(.quiet)` | `Buttons.swift`, `IconButton.swift`, `Fields.swift` |
| Text input | `BoxedTextField`, `SearchField`, `TextArea`, `.fieldChrome(focused:)` for a custom `TextField`; wrap in `LabeledField(label, hint:)` | `BoxedTextField.swift`, `Fields.swift`, `TextArea.swift`, `FormFields.swift` |
| Read-only text as stored | `CodePreview(text:)` | `TextArea.swift` |
| A sheet | `FormSheet(title, description:, width: .form / .review / .comparison) { …; FormFooter { Cancel; Primary } }` | `FormSheet.swift` |
| Wrapping chips | `ChipFlow` | `ChipFlow.swift` |
| Permissions and the vault | `PermissionPrompt`, `PermissionEmptyState`, `VaultStatusView`, `SettingsRow` | |
| Window chrome | `NavItem`, `TopBar`, `PaletteTrigger`, `StatusLine` | `Shell/ShellParts.swift` |

When a view needs a piece that two features would share, add it here rather than in a feature folder.

## Quick Panel (`QuickPanelPascalTheme.swift`)

| Piece | What it is |
| --- | --- |
| `PascalInk` | Frosted panel palette: surfaces (`overlay`, `band`, `toast`, `pane`, `header`, `titleBox`, `selection`, `hover`, `activePill`, `scrim`), hairlines (`activeRule`, `searchRule`, `idleRule`, `subtleRule`), text hierarchy (`title`, `primary`, `footer`, `inactiveTitle`, `empty`, `meta`, `context`) and signals (`cyan` running blue, `gold` amber, `coral` attention red, `notice`, `dotIdle`). `QuickPanelPascalSkin.Ink` is an alias. |
| `PascalType` | SF Pro system sans for UI copy (`.panelFont(_:)` in `QuickPanelFont.swift`) and SF Mono for badges, commands, metrics, and code (`.panelMonoFont(_:)`). |
| `PascalMetrics` | Panel (`20 pt`), modal (`16 pt`), card (`12 pt`), row (`8 pt`), and search (`16 pt`) radii, `36 pt` row height, `40 pt` section height, `32 pt` search pill height, and `0.14 s` / `0.16 s` ease-out motion tokens. |
| `PascalPane` / `QuickPanelFrameBox` / `QuickPanelMonitorBox` | Translucent `12 pt` rounded frosted cards with `0.5 pt` hairline rules. |
| `QuickPanelStatusDot`, `QuickPanelBadgePill`, `QuickPanelSectionHeader`, `QuickPanelCircleButton`, `QuickPanelKeyCaps`, `.pascalSelection` | Shared frosted status dots, monospaced capsule badges, section headers, circular hover icon buttons, chord-split key cap pills, and `8 pt` rounded selection highlights. |
| `QuickPanelMeter`, `QuickPanelAreaGraph`, `QuickPanelSparkGraph` | Frosted capsule progress meters and `6 pt` rounded gradient area and bar sparkline graphs (`QuickPanelMonitorViews.swift`). |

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
