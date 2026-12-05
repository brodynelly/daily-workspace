# Testing

## Automated

```sh
swift test
```

- `Tests/DailyCoreTests` covers the pure logic: spring and caret physics, the daily-note template, vault load/save/conflict/append, path containment (including symlinks), tasks, persistence, and the search index.
- `Tests/DailyWorkspaceTests` covers the app's stores against fakes (see [ARCHITECTURE.md](ARCHITECTURE.md#protocol-boundaries)):
  - `NoteDocument`: autosave, external changes, conflict resolution, recovery failures
  - `TaskStore`
  - `AppModel`: capture, and today-note identity
  - `AssistantSession` and `AnthropicClient`
  - `CalendarService`
  - `RemindersService`
- The main window's rules are tested without drawing it:
  - `WorkspaceShellTests`: sidebar selection, the one inspector (AI or a screen's content, closed on a section change, never over Settings), Ask AI availability, sidebar fitting, the order in which the toolbar gives way (`ToolbarFit`), the Go chord hint, control sizes, the sidebar footer at every icon size, the system-font type roles and the Open Loops badge (exact counts only, never unread mail, hidden for a capped read).
  - `DesignSystemTests` and `ComponentStyleTests`: Luuna's colour tokens, AA text and 3:1 marks in both schemes (on the grouped ground too), one mark per tone, green only for success, the macOS type scale, and the component layout rules (wrapping instead of truncating, whole identities in tooltips).
  - Screen layout and presentation: `TodayScreenTests`, `ProjectsLayoutTests`, `OpenLoopsLayoutTests`, `OpenLoopsViewTests`, `NotesLayoutTests`, `CalendarLayoutTests`, `AssistantLayoutTests`, `SettingsLayoutTests`.
  - `SearchScopeTests`: Notes search and Backlinks never list, match or excerpt an excluded path or the `CANARY` text in `Tests/Fixtures/vault`.
  - `NotesBrowserTests` (a click or Return opens, the arrow keys only highlight, today's note is created only by an explicit control), `MarkdownBlocksTests` (the block parser behind the Notes preview, Today's note preview and Assistant answers, and `webLinksOnly` keeping only web links clickable), `MainWindowShortcutRouterTests` (week and Stop shortcuts before the toolbar; Stop while typing) and the Increase Contrast token ratios in `DesignSystemTests`. `testDynamicColourFollowsIncreaseContrast` skips unless the system setting is on, because macOS gives the high-contrast appearance only then.
  - `OnboardingTests` and `OnboardingSettingsTests` (DailyCore): the `onboardingCompleted` key (missing, true, false, malformed), the show/hide rule, an existing install with a vault never seeing setup and writing nothing at launch, an unreadable settings file never showing setup, the page order, completion exactly once, and a run of every page against fakes in which Calendar is allowed only after Allow access… and Reminders and Mail are never requested.

### Screen snapshots

The snapshot harness renders every main-window screen and key state to PNG for review. It is opt-in: without `DW_SNAPSHOT_DIR` both tests below are skipped, so plain `swift test` writes nothing.

```sh
# Every scene, light and dark (a few minutes)
DW_SNAPSHOT_DIR=/absolute/path/to/snapshots swift test --filter ScreenSnapshotTests

# Only the scenes whose "<screen>-<state>" contains the text, at 1x
DW_SNAPSHOT_DIR=/absolute/path/to/snapshots DW_SNAPSHOT_FILTER=notes DW_SNAPSHOT_SCALE=1 \
  swift test --filter ScreenSnapshotTests

# The shared component gallery
DW_SNAPSHOT_DIR=/absolute/path/to/snapshots swift test --filter ComponentStyleTests/testRenderComponentGallery
```

- **Names:** `<screen>-<state>-<light|dark>-<width>.png`, for example `openLoops-mailHeavy-dark-860.png`. Screen and state are lowerCamelCase, so a name splits on hyphens. The gallery writes `components-gallery-<light|dark>-<900|460>.png`; with `DW_SNAPSHOT_FILTER` set, it renders only when the filter is part of "components-gallery" (for example `components`).
- **Sizes:** 1440×900 and 860×620 by default; `minimumWidth` scenes draw the 760×620 minimum width, `smallestWindow` scenes (and the third `onboarding-welcome` image) the 760×592 smallest window frame (`SnapshotRenderer.smallestSize`: the 760×540 content minimum plus the toolbar), and `projects-wholeDetail` a 1440×1800 window. Images are at the window's backing scale (2x on a Retina Mac) unless `DW_SNAPSHOT_SCALE` is set.
- **Scenes** (`ScreenSnapshotTests.scenes`):

  | Screen | States |
  | --- | --- |
  | `today` | `populated`, `noVault`, `inspector` (the AI inspector), `calendarOff`, `minimumWidth` (heavy, capped Mail) |
  | `projects` | `browsing`, `selected`, `minimumWidth`, `wholeDetail` |
  | `openLoops` | `populated`, `mailHeavy` (a capped Mail read), `remindersAllowed`, `minimumWidth` |
  | `notes` | `editor`, `backlinks`, `search`, `preview`, `conflict`, `noNote`, `minimumWidth`, `smallestWindow`, `askAI` (block Markdown answers in the AI inspector) |
  | `calendar` | `notAuthorized`, `week`, `minimumWidth` |
  | `assistant` | `conversation`, `details` (the conversation details inspector), `empty`, `notConnected`, `minimumWidth`, `smallestWindow` |
  | `settings` | `vault`, `ai`, `permissions`, `editor`, `keyboard`, `luuna`, `noVault`, `minimumWidth` |
  | `capture` | `sheet`, `minimumWidth` |
  | `palette` | `open` |
  | `onboarding` | `welcome` (through the real first-launch hook), `vault`, `vaultChosen`, `calendar`, `calendarAllowed`, `ai` |

  To add a state, append a `SnapshotScene(screen:state:options:sizes:onboarding:prepare:)`; `sizes: [SnapshotRenderer.minimumSize]` draws only the minimum width and `[SnapshotRenderer.smallestSize]` only the smallest window. `onboarding:` draws the setup sheet open at that page; only `onboarding-welcome` goes through the real hook (`SnapshotOptions(onboardingCompleted: false)`). Set `workspace.model.navigation.screenInspector` after `go(_:)`, because a section change clears it.
- **Hermetic:** every source is a fake over a disposable copy of `Tests/Fixtures/vault`. No EventKit, Keychain, network, Mail, `lu` or real vault is touched, and the global capture shortcut is unbound. The window is a real `NSWindow` ordered 30,000 pt off every display; the image is the window server's composite of the test's own window (no Screen Recording permission), so the title bar, unified toolbar, native sidebar and any sheet appear.
- **Review:** after every UI change, render the screens you touched and look at each image as a light/dark pair at 1440, 860 and 760.

What the snapshots cannot show, and why:
- **The inactive app.** The app is never activated and AppKit never makes the window key (it only reports itself key), so window titles, traffic lights, prominent (accent) buttons and text fields draw in their inactive, grey state. That is expected, not a bug.
- **Interaction.** Hover, focus rings, pressed states, key presses, menus and popovers opened, the toolbar's More menu open, drag, context menus, streaming answers, dictation, spoken replies, the folder panel and sheets other than Capture and the palette are not drawn.
- **View-local state.** State held inside a screen (`@State`), such as a typed Notes search query, an expanded mail group, the Open Loops composer, an open ticket disclosure, Show more on a goal or the Project list toggled on, is unreachable unless a scene sets it from outside.
- **The clock.** Content uses the real current date and time. The Calendar grid's opening scroll follows the clock while the week holds today, so a render shows only the case for the time it ran (the early-morning and evening cases are unit-tested). Dates and "today" markers change from day to day.
- **Real sources and permissions.** Only fixtures: Calendar is either allowed or not yet requested (denied, restricted and unavailable are unit-tested), Reminders is allowed or not, and there is no real vault, Mail or Luuna runtime.
- **System settings.** VoiceOver, Reduce Motion, Increase Contrast, Reduce Transparency and the sidebar icon size are not applied; materials show their plain fill because there is no desktop behind the window. The Increase Contrast token values are tested by contrast ratio instead.
- **Capture depends on the session.** On some runs the window server's composite came back fully transparent for every window with an attached sheet (Capture, the palette, onboarding) and without the sidebar's SF Symbol icons, on `ui-overhaul` as well as later branches, while the same scenes had drawn correctly earlier that day. Check for blank (all-transparent) images and missing sidebar icons before reading anything into them, and re-render later.
- **Real panels and prompts.** The onboarding pages after welcome are drawn at a given page, not reached by clicking, and no `NSOpenPanel` or EventKit prompt appears over the sheet.

CI is intended to run both linters, bundle the app, and check that Calendar, Reminders and Mail Automation usage strings are embedded in its `Info.plist`. This document does not certify the current build, tests or linters as passing.

## Manual checks

These depend on real hardware, permissions, accounts or input methods. Run them from the bundle (`./scripts/build_and_run.sh`) against **a copy of a real vault**, with the owner's consent for each external permission and live account. Do not write to Org or Luuna or exercise shutdown/cancellation: the owner declined those app actions. Reviewed B/E Markdown saves are permitted only in the disposable vault after explicit confirmation.

### Editor and caret

1. The animated caret lines up with the real insertion point in all of these situations:
   - while typing
   - when lines wrap
   - while scrolling
   - after resizing the window
   - after undo
   - with an IME (try Japanese or Pinyin)

   If it drifts, fix it in `CaretTextView.caretRect()`.
2. The system caret is actually hidden while the animated one is showing (`setNativeCaret`). On macOS 14+ this relies on `NSTextInsertionIndicator.displayMode` plus a clear `insertionPointColor`.
3. Check Railgun and Pixiedust in Light and Dark mode. Their particles should disappear when Reduce Motion is on, while text is selected, and during IME composition.

### Vault

4. The vault bookmark survives a restart. Moving the vault shows the "Vault unavailable" state.
5. Edit the open note in Obsidian while it is open here:
   - With no unsaved changes here, the note reloads.
   - With unsaved changes here, the conflict banner appears.

   Try both *Reload from disk* and *Keep my version* in the conflict strip. Check that the discarded version appears in the recovery folder (*Show recovery folder*).
6. Capture to **Today's Note** while a different note is open. The editor should stay on that note, and today's note on disk should gain the line.
7. With a synced vault on two Macs (or a disposable synced vault), check that external updates arrive and that conflicting edits are handled. Availability and offline behaviour are the sync provider's responsibility.

### Capture

8. Test ⌘⇧Space from another app, with the main window closed, and after cancelling a capture. If the shortcut is unavailable, check that the menu-bar fallback works.
   In a disposable copy of the vault, capture to the existing Quick Notes file and a named new `00-inbox/*.md`: confirm each exact before/after preview, inspect the resulting Markdown and verify nothing changed on Cancel. An existing Inbox filename, missing parent, excluded folder, dirty open editor, edited target between preview and confirmation, or switched vault must refuse and retain the draft. For a cited Assistant answer, edit the proposed body, choose an eligible existing or new path yourself, review the full before/after and confirm; the model must not select a destination or save by itself.

### Permissions and accounts

9. Grant and then deny Calendar and Reminders access in the built bundle. Use **Settings → Permissions** and the in-screen prompts, and check that "Open System Settings" opens the right privacy pane.
10. Create, edit and delete a test event occurrence. Add and complete a test reminder.
11. Enable the Assistant, enter an Anthropic or OpenRouter key, and send a message using a disposable note. Test Stop and an authentication failure, then remove the key. Live API calls need your credentials. From Quick Panel File → Quick AI Chat, confirm the shared contextual Assistant opens without duplicating the conversation.
   With separate permission consent on the built bundle, tap the microphone in Assistant and check dictation fills the draft but does not send it. Deny or revoke either microphone or Speech Recognition permission and confirm no recording continues; if on-device recognition is unavailable, confirm the app refuses instead of falling back to remote recognition. Turn spoken replies on, send a disposable question, verify only the final reply is read aloud, then turn it off and confirm speech stops. Close the composer while dictating and verify the microphone stops.

### Native project data and Mail

12. With owner-provided Luuna loopback credentials and `~/.local/bin/lu` installed, check the native JSON CLI project board, ticket detail and Home projections against the owner's actual runtime. In Projects compare linked and unlinked projects, empty versus unavailable sources, ticket status, due dates and the Markdown hub context. Local tasks, Reminders and opt-in Mail appear in Open Loops instead. Confirm the app only performs fixed read-only CLI queries; do not approve external writes by testing this.
   In Assistant and Quick Panel Agents, select a historical run and compare native run detail and `lu follow <run> --after 0 --json` event sequences. Confirm the event stream resumes without duplicate rows on a dropped read, disconnect or token switch clears old events, and the run's state never closes its related ticket. Do not start or cancel a live run to exercise this.
   With a disposable or stopped Luuna configuration, verify the selected `~/.local/bin/lu` launcher honors `LUUNA_NO_AUTO_START=1`: a read must refuse without building, starting or initializing the runtime. This is a launcher deployment contract; a fake reader or ordinary `swift test` cannot certify another Mac's wrapper.
13. With the owner's consent, leave Mail off and confirm no Automation prompt or Mail rows. Enable **Settings → Permissions → Enable Mail metadata**, trigger a read and grant then deny Apple Mail Automation in System Settings. Check flagged and Important unread metadata (rows read "Flagged" or "Unread", never an AppleScript property string), blocked versus empty states, and verify no message body or Mail source appears in Assistant citations, prompts or tool results. With more than 100 flagged or Important unread messages, the source strip says "100+ messages, capped", Mail-dependent counts carry a "+", and the Open Loops sidebar badge is hidden. With Mail off, the strip's *Open Settings* lands on Settings › Permissions; with Mail Automation denied, *Open System Settings* opens Privacy & Security › Automation. Disable Mail again.
14. Separately opt into clipboard change count and Kitty window border under **Settings → Permissions**. Confirm clipboard contents and terminal text are not read, the border changes only when Kitty quick access is active, and disabling either toggle stops that integration. Check macOS Accessibility consent before testing border/window focus.

### Quick Access Pascal

15. In the bundled app, exercise all panel routes (Home, Agents, Sessions, Files, Projects, Workspaces, SSH, tmux, Shortcuts, Attention, System, Turbo Music and Calendar). With another app frontmost, show/toggle the panel and check keyboard focus moves to it and returns correctly on Escape, ⌘W or ⌥X. Check ⌘0…⌘9, ⇧⌘A/S, ⌘F, ⌘R, Tab/⇧Tab, arrows, Page Up/Down, Return and function-key actions with real selections; avoid destructive source actions. Compare Calendar today with the main agenda and check Music permission/failure states.
   Check End Shuffle in the native and SwiftUI music menus, the lower-right panel mouse corner, and opt-in Zen Browser pointer centering only after Accessibility consent. With another app frontmost, run notification-only `daily palette-reload`, `attention-refresh` and clipboard refresh on a cold app launch; none should bring the app forward.
   On every route the panel opens without the search pane and the list fills the space. `?` reveals and focuses search (a `?` typed inside a query is inserted), F3/⌘F also reveal it, and Escape on an empty query hides it; while hidden, the item count, music state and errors show at the right of the menu strip. List rows and their selection band are vertically centred (compare Shortcuts, Workspaces and Music screenshots). The menu strip shows icons with a tooltip and VoiceOver name for each menu.
   In tmux (⌘8), check that the Rex section lists `rex ls` sessions next to the tmux rows, and that Return switches Rex.app to that session through `rex do session.select` (this requires Remote Control under Rex settings → Rex Server → Client Info). With Rex quit or its server stopped, check that the section shows one unavailable row while tmux still works. The panel always passes `--autostart=false`, so it never starts a Rex server.
   With the panel visible, open an AppKit menu or permission dialog and verify it stays open; switching to another app must still hide it without pulling focus back.
16. Bundle with `scripts/bundle.sh release`; inspect `build/DailyWorkspace.app/Contents/MacOS/daily`. Run `scripts/install_daily_cli.sh` only with the owner's consent: check that it creates only `~/.local/bin/daily`, refuses to overwrite an unrelated path and that `--remove` removes only its own symlink. The installer must not start the app. Invoke `daily status`, `show home`, `toggle projects`, `inspect` and `hide` deliberately, accounting for the CLI's app-starting behavior; check errors with the app unavailable.
   With the app installed under Applications, check `daily login status`, then explicitly `enable` and `disable` Start at Login and inspect the returned native status. `requiresApproval` is not a successful login registration; approve it in System Settings before relying on startup. Keep the old launchers until startup and rollback have both been exercised.
   On cold start, `daily status` must reach the app's control socket even if a login Keychain credential needs reauthorization. The Assistant defers its selected-provider key check until its page, inspector or AI Settings opens; Luuna remains not checked until its background token read finishes. Ad-hoc app updates or moving the bundle can cause macOS to request the login Keychain password for previously saved entries; do not automate, unlock or alter the owner's Keychain just to force that case. The blocked-reader tests exercise socket responsiveness and deferred Assistant loading.
17. Check that the bundled VGA font is present, renders legibly in the panel and retains its documented system monospaced fallback if the font is unavailable at runtime. Measure focus latency, panel refresh and large-list scrolling on the owner's hardware before claiming performance or original QAP manual parity; neither is certified here.

The old integration preview's `setup/check.sh` invoked `qap doctor`, which checked six helper files as well as the service. `daily status` and `daily inspect` do not check helper files, and `daily doctor` is not a supported command. The owning dotfiles `setup/check.sh` now checks those six paths directly and checks the live `daily` service only if it is already running; it does not start the app.

The QAP integration preview was used as a call-site inventory, not applied as a patch. The live dotfiles now route the QAP/QAM chords, SketchyBar actions, Kitty agent shortcuts and palette/attention notifications to `daily`; the Apple item uses `daily toggle system`, not QAP's `toggle apple`. The owning dotfiles `setup/check.sh` retains the six helper-file checks formerly performed by `qap doctor`. The retired QAP/QAM bundles remain in `dist/` for rollback, and independent Hammerspoon desktop/Focus/display routes remain loaded. Before replacing the bundled app, close or save any open note: `./scripts/build_and_run.sh --verify` asks the running app to quit.

#### Cutover evidence (2026-11-15)

| QAP §8 parity area | Observed on the unlocked desktop | Remaining live checks |
| --- | --- | --- |
| Panel and views | Signed release installed in `~/Applications`; all 13 routes responded through `daily show`/`inspect` and rendered. Home, System and settled Music were compared with QAP; other routes showed explicit SSH/tmux empty states and unavailable Luuna runs. F1 opened the Help dialog; F10 and ⌥P/⌥S opened native Music menus, including End Shuffle. Finder → panel → ⌘W restored Finder; app switches hid the panel without focus theft. | SketchyBar obscures the native status item, so Option-click has not been witnessed. Full view-by-view pixel comparison and VoiceOver still need hands-on checks. |
| Keys and look | With the panel focused, Down, Page Down, End, Home, Tab/⇧Tab, typed search, Escape, ⌘0…9, ⌘⇧A/S, ⌘W, ⌥X and route-specific F-keys changed the expected state. Pointer selection returned focus to document typing. Music F5/F6 visibly moved volume by 10% and were restored to 100%; the menu steps passed a focused automated test. End Shuffle left playback stopped. Synthetic skhd dispatch reached the installed app for QAP/QAM chords; Home/System/Music showed bundled VGA typography. | Physical Go60 key travel, Space playback (not invoked on the owner's library), precise styling and accessibility/VoiceOver remain unverified. |
| Integrations and permissions | Native login registration returned `enabled → notRegistered → enabled` and remains enabled; old QAP/QAM app processes and their login-item names were absent. Opted-in clipboard change-count drew then cleared SketchyBar feedback without reading contents. Kitty quick access produced a border exactly 2 pt larger on each side and cleared it when closed, without reading terminal text. Music Automation accepted read/volume commands. Calendar was granted by the owner and Settings showed **Allowed**; Mail remains off. | Reminders shows **Not allowed yet** and is deliberately left off at the owner's request pending a separate Obsidian ownership proposal. Do not power-cycle Bluetooth, restart macOS, revoke old permissions or claim a live rollback based on static review. |
| Performance and source state | Hidden-panel `top` snapshots 2–5 each showed 0.2% CPU (first snapshot 0.0%), matching QAP's historical hidden-idle figure under a different process/sample. Five **locked-session** `daily show shortcuts` CLI-to-ready samples had a 29.23 ms median (12.05, 34.56, 28.43, 29.23, 34.87 ms); QAP's historical CLI-to-UI-state median was 34.84 ms under its own methodology. These samples do **not** measure a visible frame. | Measure unlocked visible-frame latency and large-list scrolling before claiming QAP's approximately 12 ms show target or full manual speed parity. |

Independent reviewers checked each §8 Panel, Views, Keys, Look and Behaviour/performance bullet against implementation and tests. The review found and corrected the canonical Luuna workspace scan, Music Play/Shuffle menus, pointer-to-keyboard pane focus, Escape Music polling, attention warning color/prefix and sleep/wake handling, the `daily --help` route list, and the on-demand offline doctor check. The unlocked pass additionally caught Music volume-step and stale busy-feedback regressions. Source and automated-test findings do **not** complete the remaining manual cells above.

The owner later unlocked the desktop for the focused checks above. Keep retained QAP/QAM bundles and the scoped rollback plan (`dotfiles-mac/skhd/README.md`) until physical-key, status-item, permission-dependent and live rollback checks are complete. The reverse route patch passed its preflight, and an isolated checkout of the pre-cutover configuration passed skhd lint (65 bindings); a live rollback has not yet been exercised.

On 2026-11-15, `swift build`, `swift test` (exit 0: 368 app and 114 core XCTest cases plus three Swift Testing cases), `swift format lint --strict --recursive Sources Tests Package.swift`, official swift-format 601.0.0 strict lint and `swiftlint --strict` (0 violations in 249 files) passed. The release bundle built, passed VGA hash and signature checks, was installed and answered `daily status`. [CI run 43742323216](https://github.com/brodynelly/daily-workspace/actions/runs/43742323216) passed lint, build, test, bundle and usage-string checks for commit `583bad8eae`. The 601.0.0 binary was compiled with Swift 6.4.2, so its local run checks formatter rules, not Swift 6.1 compilation or macOS 15; CI performs the repository's supported hosted checks.

`./scripts/build_and_run.sh --verify` was not rerun after the latest fix: it quits the installed app and foregrounds a debug bundle while the owner is actively using the desktop. The installed signed release, control-socket smoke and hosted bundle check passed, but do not substitute for a claim that this particular local script was run.

### Main window

These are the parts of the native shell and the screens that the snapshots cannot show (see [Screen snapshots](#screen-snapshots)). Check each at 1440, 1100, 860 and the 760 minimum width where it depends on width, in light and dark, against a disposable vault, and never invoke a write action without consent.

#### Shell

- **Sidebar.** Click the leading toolbar button, then press ⌃⌘S (View › Hide Sidebar), to hide and restore the sidebar. The screen column expands; Go, ⌘1…⌘7 and `G` then a screen letter still navigate while it is hidden; VoiceOver announces “Hide Sidebar” or “Show Sidebar” for the current state. With System Settings › Appearance › Sidebar icon size set to Large, Settings and the vault line at the bottom of the sidebar must not clip. The Open Loops badge shows only an exact count and disappears while a source is not read yet, failed or capped.
- **Go chords and the hint.** Outside a text field, press `G`: the Go to… control shows a keyboard mark and “Go to: T P O N C A F” until the second key or the timeout, and `G` then `P` opens Projects. In a text field, `G` types a letter and nothing navigates.
- **Toolbar at narrow widths.** With the sidebar shown, the Go to… field shortens, then becomes a magnifying-glass button, then at the minimum width the screen's own actions fold into one More menu. In the More menu, toggles are checkmark items (Notes' Note list, Preview and Backlinks; Projects' Project list; the Assistant's Details) and the Open Loops Filter menu is a submenu. Calendar's Previous week and Next week (⌘← and ⌘→, at 760 pt with the sidebar shown) and the Assistant's Stop (⌘.) still work by keyboard while folded, and ⌘. also stops a streaming answer while the composer has focus. Ask AI and Capture stay visible at every width and never move between screens.
- **Inspector and sidebar fitting.** Below 1100 pt, opening the inspector (Ask AI, Notes › Backlinks or Assistant › Details) hides the sidebar, and closing it brings the sidebar back; showing the sidebar yourself while the inspector is open keeps it, even as you resize, until the inspector closes. Ask AI and a screen's inspector replace each other. Switching screens closes a screen's inspector; opening a note from Backlinks keeps it open. The inspector's content fills and scrolls in its column at every width you drag it to.
- **Settings.** Open Settings through the sidebar, ⌘, and the command palette; each replaces the current content rather than opening another window. The toolbar's Back item, Esc outside a text field, and choosing a screen in the sidebar each restore the prior screen, also with the sidebar hidden. Esc in a Settings text field must not leave Settings. Ask AI is hidden and no inspector shows over Settings. At the minimum width the tabs are a pop-up menu.
- **The AI inspector.** On each workspace screen except Assistant, toggle the right-side AI inspector with `?` or Ask AI. On the Assistant screen and over Settings, Ask AI is hidden and `?` does nothing; returning to another screen shows the inspector again if it was open. Closing it and switching screens keep the same in-memory transcript and unsent draft. In Calendar select a day other than today, in Projects select a project, in Notes open an eligible note: navigation alone never contacts the provider, and an explicit Ask includes only the displayed day or the scope-checked project or note identifier, with source-backed citations. An excluded note path and Mail metadata must not be sent. The Assistant stays off until explicitly enabled with a key; live API checks need credentials and a disposable vault.
- **Configurable keys and the shortcut recorder.** In Settings › Keyboard, search for a command, click Rebind and press one key, then Rebind again and press a two-key sequence; both save. Rebind then Esc cancels. Clear and reset them, then relaunch to confirm a binding persists. Conflicts and reserved keys are refused without losing the prior binding. While recording, an existing menu shortcut must not fire and the global capture hotkey must be suspended. `/` opens Notes search, `?` the AI inspector, F1 the Keyboard tab, and `G` then `P` Projects, only while a text field is **not** focused. A remapped Quick Panel route no longer responds to its old key; contextual F2/F4–F8 and modal keys keep their fixed behaviour. Check the menu, toolbar tooltips, sidebar tooltips and palette labels after remapping.
- **Search fields.** In the Projects filter, the Notes search field and Settings › Keyboard's search (all the shared `SearchField`, an `NSSearchField`), Esc clears the text and the clear button resets it; in Notes a second Esc, or Done, leaves search. Neither the Projects filter nor the Keyboard search takes focus when its screen appears, and Esc in the Keyboard search never leaves Settings.
- **Hover row actions.** Hover a local task in Open Loops: edit and delete appear, and they stay in the context menu and as VoiceOver actions. Hover rows in a grouped section and on the plain page: the highlight shows on both grounds.

#### Screens

- **Open Loops triage.** Select rows with the arrow keys. Space on a local task completes it, and again reopens it; Space on a reminder shows "Complete “…” in Apple Reminders?", where Complete in Reminders completes it and Cancel does nothing; Space or Return on a mail subject group expands it, its messages indented under it. Return or a double-click on a local task opens the edit sheet; on a mail group it toggles the group. Delete on a local task asks first, then offers undo. Right-click a Mail row: no menu. Collapse and expand Unread mail and single groups. Use the toolbar Filter menu (also inside More at the minimum width) and Clear filter. With Reminders not allowed, the toolbar has only New task and the strip's *Allow access…* shows one system prompt; afterwards reminders are listed and the toolbar's New pull-down opens New task on a click and offers New reminder in its menu. Due rows read "Due Nov 24 · ◆ overdue" or "▲ today", the same as on Today.
- **Today.** At each width, capture to each destination; Quick Notes and Inbox still require the exact-path review. The no-vault state appears in Today's note with *Choose Vault…*, and Capture stays the only accent button. The Needs you count equals the Open Loops sidebar badge; with a capped Mail read it shows "—" and "Mail read capped at 100". Due rows read "Due Nov 24 · ◆ overdue" or "▲ today". A `file://` link in today's note is not clickable.
- **Projects.** At 1440 the list and detail sit side by side; at 860 and 760 the list folds away once a project is selected, and the toolbar's Project list toggle (inside More at 760) brings it back. The filter matches name, key, folder or tag. A row's context menu offers Open in Notes, Show in Finder and Copy path; the project note path's icons reveal it and copy the exact vault-relative path. *Add checkout…* opens a folders-only sheet; choosing a folder adds it (to `associations.json` only) and Remove removes it; with a newer or unreadable `associations.json`, both are disabled and the callout shows. A goal longer than one paragraph shows Show more; one over 600 characters expands to the whole text from the note. For a bound Luuna project, a ticket opens in place, *Show ticket* on a board card opens the matching ticket, and native statuses show verbatim with a tone mark and are never green.
- **Notes.** At 860 and up the note list shows (while the preview shows, only from 960 pt of page width); at 760 it starts hidden and the Note list toggle (in More) shows it. Arrow keys through the list open nothing and keep Recent's order; Return or a double-click opens the highlighted note, and a click opens it. The note's first line is never under the toolbar. ⇧⌘F from another screen opens Notes with the search field focused; typing filters and Return opens the first result. On the real vault, search `CANARY` and browse All notes: nothing from `_private/`, `04-archive/`, `templates/`, `00-inbox/automation|remarkable|kb-intake|.ingest`, `*-board.md`/`*-kanban.md` or nested repositories appears, and Backlinks lists no links from those paths. With today's note missing, clicking or arrowing to the Today row writes nothing; its Create button (or Return, or the context menu's Create today's note) creates it. Preview renders headings, lists and tasks. The status bar path is selectable.
- **Calendar.** Without access, the bar over the dimmed grid offers *Allow access…* while access was never requested and *Open System Settings* when it is denied or restricted, and New event is absent; granting access fills the week and New event appears. While the week holds today, the grid opens where the clock can be seen: before 7:15 AM the hour before now is at the top, in the evening at 860×620 the current-time line is centred, and otherwise it opens at 7 AM; another week opens at 7 AM, and returning to this week scrolls to now again. Without access the week header stays legible. With keyboard navigation on, Tab reaches week blocks and rail rows with a focus ring, and Return or Space opens the editor. Double-clicking an event block or a rail row opens the editor; *Delete…* asks first.
- **Assistant.** The Details toggle opens and closes the inspector, and choosing a question there scrolls the transcript to it. The composer grows to 6 lines and then scrolls; Return adds a line and ⌘Return (or the rebound `assistant.submit`) asks. Ask is disabled while an answer streams, and Stop (⌘.) works from the toolbar. Dictation starts and stops with its listening line; the spoken-replies toggle speaks the next finished answer. An answer's More menu offers *Draft a note from this answer…* only when the answer read a Markdown note; it opens the Notes review, and nothing is saved before confirmation. Note chips open notes; record chips copy their IDs. The AI inspector on Today shows the same chat compactly.
- **Capture and the palette.** In the Quick Capture sheet and the Capture window, Return and ⌘↩ both capture and Esc cancels; Quick Notes and Inbox show *Review…* and open the exact-path review. In the ⌘K palette, ↑/↓ move the accent selection, ↩ runs, Esc closes and hovering selects.

#### Appearance and accessibility

- **Light and dark.** Switch System Settings › Appearance between Light, Dark and Auto with the app open: every screen, sheet and inspector follows without a relaunch, and no text or mark loses contrast.
- **VoiceOver.** Go over the sidebar (screen names, the badge, the vault line), the toolbar items (labels and shortcuts), the Open Loops strip, section headers and rows (with their Edit and Delete actions), the Assistant's mic, speaker, Ask, More and source chips, and a Notes row (its name, then its path as the value). A state is read as words, never as colour alone, and every path, id and hash is read whole.
- **Keyboard only.** With System Settings › Keyboard › Keyboard navigation on, Tab reaches every control on every screen with a visible focus ring, and the sidebar, lists and inspector move with the arrow keys.
- **Reduce Motion.** With it on, screens appear without the entrance fade, the sidebar toggle and transcript scrolling do not animate, and the editor uses the system caret.
- **Increase Contrast.** With it on, native controls take the system's higher-contrast look in both appearances, token-drawn hairlines, borders and muted text darken (light) or lighten (dark), the Calendar grid without access is dimmed less, and every state still reads as a tone mark plus words. Note any token-drawn fill or badge that does not strengthen.

#### First launch and signing

- **Onboarding.** On a fresh app folder with no vault configured (a separate macOS user account is safest; never delete the owner's `~/.config/daily-workspace/`), the first launch shows onboarding: welcome, choose the vault (the existing bookmark flow), Calendar access (optional) and the AI assistant (off by default, with a link to Settings). It never requests Reminders or Mail. Return continues and Esc skips. Choosing a vault keeps the sheet open and shows the path whole. *Allow access…* shows the macOS Calendar prompt, after which the badge reads Allowed. Finish lands on Today; Open AI settings lands on Settings › AI, and Back returns to Today. It does not appear again once completed or skipped (closing the window mid-setup shows it again next time), and an existing install with a vault never sees it.
- **Signing.** Build with `scripts/bundle.sh release` and check the identity it reports and `codesign -d -r- build/DailyWorkspace.app`, as described in [RELEASING.md](RELEASING.md). With a stable identity (Developer ID or a self-signed certificate), Calendar permission granted to one install survives the next install; with ad-hoc signing, `bundle.sh` warns that it will reset.

### Accessibility

18. Do a VoiceOver and keyboard-only pass over the Quick Panel too, with Reduce Motion both on and off. The main window's pass is under [Appearance and accessibility](#appearance-and-accessibility).

### Logs

19. Run `./scripts/build_and_run.sh --app-logs` and exercise conflicts, capture and permissions. Check that log lines appear and that none contains note text, chat content or keys.
