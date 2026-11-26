# Native UI overhaul

Date: 2026-11-26. Status: implemented on branch `ui-overhaul`, pending the owner's merge. Approved by the owner ("keep Luuna's meaning rules, replace its shell with native macOS"; execute every phase). What shipped differently from this document is listed under [What shipped and deviations](#what-shipped-and-deviations).

The main window was a port of Luuna's web design system (Mantine tokens, a Tauri webview layout). It reads as a web page inside a Mac window: a hidden native toolbar with a custom 56 pt top bar under the title bar, a hand-drawn sidebar the same colour as the content, a 16 pt web type scale, content pinned left at 1200 pt, a description sentence on every page, and raw internals in the UI. This overhaul replaces the shell and the visual language with native macOS idioms while keeping every meaning rule.

## Scope

In scope: the main window (`RootView`, `Shared/Shell`, `Shared/Components`, `Shared/Theme`), the six screens, Settings, the Capture sheet/window, the command palette, onboarding, distribution scripts, light/dark and accessibility, user-facing copy, and docs.

Out of scope, never edit:

- The Quick Panel: `Sources/DailyWorkspace/Features/QuickPanel/**`, `Sources/DailyCore/QuickPanel/**`, `Tests/DailyWorkspaceTests/QuickPanel*`. It keeps its Pascal style. Do not remove or rename any shared symbol it uses (it uses `Space` tokens); additive changes only there.
- `Sources/DailyWorkspace/Features/Assistant/AssistantSession.swift` and the Assistant clients/tools/prompt (logic). Another agent is editing `AssistantSession.swift` on `main`. Change only Assistant view files.
- Behaviour and safety: vault invariants, write gates (T00 B/E only), `tasks.json`, Luuna read-only CLI, Org exclusion, Keychain, in-memory transcript, exclusion policy. A visual change may never change which control appears for which state, when it is enabled, or what an adapter's state produces, except where this document says so.

## Meaning rules kept from Luuna

1. Green is earned: success tone only for verified/authorised/live-authenticated states, never for "done".
2. Every state carries tone colour + shape mark + text (`Tone`, `ToneMark`, `StatusBadge`). Colour is never the only signal.
3. Reason, then next step. A failure or blocked source says what happened, then the one action that fixes it.
4. Accent means the user acts; at most one primary button per view.
5. Every item shows its native source and native status, from adapters, never from model text.
6. Every source keeps its distinct states (unsupported, unauthorized, unavailable, uninitialized, refused, partial/stale, empty, populated). An inaccessible source is never "nothing to do".
7. Identities (paths, ids, hashes) are never retyped and never silently cut. Change: they no longer appear as primary text in narrow lists. Lists show a human name; the whole identity lives in the detail view, the inspector, a tooltip (`.help`) and the accessibility value, selectable and copyable.
8. Colour tokens keep their Luuna values and WCAG checks (`ColorToken`, `DesignSystemTests`). New tokens need both schemes and a contrast test.

## Shell (Phase 1)

- `NavigationSplitView` with a `List(selection:)` sidebar in `.listStyle(.sidebar)`: native translucency, selection highlight, keyboard navigation and the system sidebar toggle. Rows: the six screens (icon + title), then Settings pinned at the bottom with the vault status line under it (`safeAreaInset(edge: .bottom)`). Settings stays inside the main window (decision 2026-11-13).
- Sidebar badges (`.badge`) where a count is meaningful and exact: Open Loops shows actionable open items (local, reminders, Luuna, flagged mail), never a capped mail count. No badge is better than a wrong one.
- Native unified window toolbar. Remove `.toolbar(.hidden, for: .windowToolbar)` and the custom `TopBar`. Scene: `.windowToolbarStyle(.unified)` (or `.unifiedCompact` if it reads better). The window title is the screen (or the open note / project); a subtitle only where it carries information. Toolbar items: the search/jump field (opens the command palette, shows ⌘K), then the screen's own actions (each screen contributes them with `.toolbar {}`), then Ask AI (`sparkles`, toggles the AI inspector) and Capture (`square.and.pencil`). Keep every existing keyboard shortcut and the Go chords working (`MainWindowShortcutRouter`, `KeyboardShortcutCatalog`, ⌃⌘S toggles the sidebar column).
- The AI sidebar becomes a native `.inspector(isPresented:)` on the detail column, not a manual overlay.
- Type scale moves to macOS sizes, keeping the `TextRole` case names so call sites compile: body 13, bodyStrong 13 semibold, bodySmall 12, label 13 medium, caption 11, overline 11 semibold, mono 12, sectionTitle 15 semibold, metric 22 semibold, pageTitle 22 semibold (only where an in-content title adds information), wordmark removed from the shell. System font (SF Pro) for everything; Outfit is no longer used by the main window. Update `testTypeRolesMatchLuuna` to the new scale and rename it.
- Pages: no description sentence under titles (`AppSection.description` stays for the palette and Help). `Page` centres its column; list/detail screens fill the width; reading content (Assistant transcript, note text) keeps a readable measure. Surfaces: content on `Theme.surface`, the sidebar on the system sidebar material. Native control sizes (regular/small), native `Form` for settings, `Table`/`List` rows with hover and selection, hairlines instead of boxes.
- Empty, permission and error states: one compact component, top-aligned near where the content would be, icon + title + one sentence + one action. No dashed boxes floating mid-page.

## Screens (Phase 2)

- Open Loops: summary as a compact source strip (one chip per source: state + one fix action such as "Allow access"), not four big tiles. "Needs you" first: local tasks, reminders, Luuna items, flagged mail. Unread mail in its own collapsible section, grouped (by sender and by subject prefix such as `[PROJECT] Issue status updated`), each group collapsed with a count. Grouping is presentation only; never infer a status from subject text. The Mail adapter reports human statuses ("Unread", "Flagged") instead of AppleScript property strings, and a capped read shows "100+" and says it was capped. Actions for a source that is not connected are hidden, not offered (no "New reminder" while Reminders is not allowed). Rows align on a checkbox column only when a row can complete. Keyboard triage keeps working.
- Assistant: a chat. Transcript centred at a readable width, user and assistant turns visually distinct, sources as compact chips under each answer (citations still open their record), the tool-call disclosure kept. Composer pinned at the bottom: text field, microphone, send, the model shown inside it; the provider disclosure is one quiet line (full text on hover/first use). "This conversation", "Read in this conversation", runs and the restart record move to a toggleable right inspector. "Review draft in Notes" appears only when the answer is a draft proposal, not on every answer that cited a note. The system prompt (`AssistantPrompt.swift`) is not changed by this overhaul.
- Notes: fix the editor overflow (the editor drew over the top bar and page header and its text rendered off-screen). A note browser beside the editor (Today, recent, project hubs, search results) using a native list; the editor fills the remaining height with the note title in the toolbar; path, character count and save status in a quiet status bar. Preview and backlinks as toolbar toggles; backlinks in the inspector. Editor body 15 pt.
- Projects: list of project names (path in tooltip), detail with name, tags, facts (hub path whole here), goal with "Show more" instead of a mid-sentence ellipsis, repositories added with a folder picker (`NSOpenPanel`), restart record section. Luuna project panel styled to match.
- Calendar: week grid always laid out; when not authorised a compact top banner explains it and offers "Allow access" over a dimmed empty grid. "New event" hidden until authorised. Month rail native.
- Today: the home. Agenda, due today, today's note and quick capture in a clear hierarchy with the date as the title.
- Settings: native grouped `Form` sections; same content and controls.
- Capture and the command palette: native sheet/panel styling, same behaviour.

## Production readiness (Phase 3)

- Onboarding: first launch only (no vault configured and onboarding not completed). Steps: welcome, choose the vault (existing bookmark flow), Calendar access (optional), AI assistant (off by default, link to settings). Reminders and Mail are never requested by onboarding (owner decision 2026-11-15); they stay user-initiated in Settings. Existing installs with a vault never see it.
- Distribution: `scripts/bundle.sh` signs with `DW_SIGN_IDENTITY` (or the first "Developer ID Application" identity found), with the hardened runtime and an entitlements file covering Calendar/Reminders, Apple Events (Mail), microphone and speech. Without an identity it keeps ad-hoc signing, without the hardened runtime, and prints that macOS will reset Calendar permission on each install. `scripts/notarize.sh` zips/DMGs, submits with `xcrun notarytool --keychain-profile "$DW_NOTARY_PROFILE"`, waits and staples. Versioning from one source of truth. Sparkle is not added: it needs an appcast host and signing keys the owner has not chosen.
- Light mode and accessibility: every screen checked in light and dark; VoiceOver labels and traits; full keyboard reachability and visible focus; Reduce Motion and Increase Contrast respected; minimum window size works.
- Copy: plain words. "hubs" → projects, "Restart record" → "Where you left off" (the ledger keeps its name in code and docs), "Sources reporting 2 of 3" → "2 of 3 sources connected", "Luuna runs" → "Agent runs", "read status: false" → "Unread". Sentence case, no "please", errors say what happened then what to do.
- Snapshot harness: `DW_SNAPSHOT_DIR=<dir> swift test --filter ScreenSnapshotTests` renders every screen and key state in light and dark to PNG for review. It is opt-in; plain `swift test` writes nothing.

## What shipped and deviations

The shell (Phase 1 and its review fixes), the seven Phase 2 branches (the six screens, Settings, Capture and the palette, and the shared components), signing, notarization and versioning ([RELEASING.md](../RELEASING.md)) and the snapshot harness are merged on `ui-overhaul`. How it is built is in [ARCHITECTURE.md](../ARCHITECTURE.md#main-window), and what to check by hand is in [TESTING.md](../TESTING.md#main-window). These are the deliberate deviations from the text above, with the reason for each:

- **Assistant, draft action.** `AssistantTurn` carries no signal that an answer is a draft proposal, and the prompt and tool logic were frozen, so "Review draft in Notes" could not be limited to draft proposals. It became "Draft a note from this answer…" in a quiet per-answer More (…) menu, shown when the answer read a Markdown note: the same gate, `AssistantNoteDraft` and Notes review as before.
- **Assistant, Ask AI.** Ask AI is hidden, and `?` does nothing, on the Assistant screen as well as over Settings: the screen is the conversation, and the inspector would show a second copy beside it. The conversation details use the `conversationDetails` screen inspector through a toolbar Details toggle, never inline or in a popover. The window subtitle is the question count; the model is shown in the composer.
- **Assistant, Markdown.** Answers still render inline Markdown only, so list markers show literally.
- **Open Loops, source filter.** Luuna is no longer offered in the source filter (All, Local, Reminders, Mail): `OpenLoopsStore` never lists Luuna items, so the choice could only show a misleading "not read yet". Luuna work stays in Projects, and the sidebar badge counts only this store's sources.
- **Open Loops, grouping.** Unread mail is grouped by subject only, not by sender. The Mail read is disclosed as message IDs, subjects and flagged/unread status, so reading senders needs an owner decision first.
- **Open Loops, layout.** At 860 and 760 pt the source strip stacks one source per line instead of wrapping. Mail-off and Automation-denied states now offer navigation fixes (Open Settings, Open System Settings) where they were plain text.
- **Notes, search exclusions (safety fix).** Notes search and Backlinks used the unscoped `VaultIndex.scan(root:)`, so they listed and excerpted excluded paths (`_private/`, generated automation and ingest, generated boards, archive, templates, nested repositories). Both now read through `VaultIndex.scan(root:scope: .standard)`, the scope every other vault read uses; `SearchScopeTests` guards it.
- **Notes, layout.** Search moved from a separate page into the note list's search field (⇧⌘F). The editor and preview split evenly in an `HStack` that cannot be dragged, because an `HSplitView` at the page's top edge extended under the unified toolbar. The note list starts hidden below a 640 pt page, and that choice lasts one visit (it is not saved). Preview now renders block structure.
- **Projects.** The free-text checkout path field was removed; checkouts are added only through the folder panel. "Show more" re-reads the hub file (read-only, scope-checked) only when the reader's 600-character bound cut the goal. The list folds away while a project is selected once list and detail no longer fit, with a toolbar Project list toggle. Native Luuna values gained a tone and mark that is never success.
- **Calendar and Today.** The week grid opens at 7 AM. The current-time line and today's marker use the accent, not red, so red stays the danger tone's. Today's one accent action is Capture, so its vault and Calendar connect states use secondary buttons.
- **Settings, Capture and the palette.** The Settings tab picker becomes a pop-up menu where the six segments do not fit. ⌘↩ in Capture works through `onKeyPress` on the text field (Return still commits if it does not reach it). Settings › Keyboard search is a plain text field, unlike the `NSSearchField` in Projects and Notes.
- **Components.** Secondary text uses the contrast-tested `Theme.inkMuted`, not SwiftUI `.secondary`, which fails AA on white.

Left as they were when Phase 2 merged (cleanups and copy, not behaviour): the unused shared `SettingsRow`, `SearchField` and `Metrics.assistantInspectorWidth`; `CalendarAccessBanner` kept in Calendar rather than shared; doc comments in frozen files that still say "restart record" or describe the old Notes modes; the Projects `AppSection.description` (palette, Help and VoiceOver), which still says "latest restart record"; and cross-screen wording ("Allow Calendar Access…" on Today against "Allow access…" elsewhere, different due-date formats in Today and Open Loops, title case in "Open Today's Note"). Phase 3 onboarding and the final light/dark, accessibility and copy pass are not described here; their own commits say what they changed.

## Verification for every change

`swift build`, `swift test` (report the real exit status), `swift format lint --strict --recursive Sources Tests Package.swift`, `swiftlint --strict`, then render the snapshots and look at them in both appearances. Never run `scripts/build_and_run.sh` or `install_app.sh`: they quit the owner's running app.
