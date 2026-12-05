# UI research and improvements

Date: 2026-11-26. Status: the first set is implemented on `main`'s working tree (uncommitted); the rest is
proposed. Builds on the native UI overhaul; every meaning rule in its 2026-11-26 entry in [DECISIONS.md](../DECISIONS.md) still holds.

## How the screens were reviewed

Every screen and state was rendered in light and dark at 1440, 860 and 760 pt with the hermetic snapshot harness
(`DW_SNAPSHOT_DIR=<abs dir> swift test --filter ScreenSnapshotTests`), so no real vault, account or the owner's
running app was touched.

## What comparable apps do

Read from primary sources where they loaded (Apple HIG; Sunsama, Akiflow, Things, Linear, Raycast, Notion
Calendar, Amie, Bear, Drafts, Craft, Obsidian, Reflect docs; Apple Mail and Reminders guides) and from MacStories,
TidBITS and Computerworld reviews otherwise. The patterns that recur:

1. **Time first on day views.** Things puts calendar events at the top of Today and greys past ones; Sunsama
   and Fantastical keep "what's next" visible.
2. **One row anatomy everywhere.** Raycast, Akiflow and Sunsama use the same row on every view: a leading
   checkbox or mark, the title, one quiet metadata line, then trailing accessories (status, source).
3. **Group by date or source, with counts.** Akiflow, Linear and Reminders' Scheduled list group a long list
   under small headers with counts; Things splits Today and Upcoming.
4. **Summaries are a way in.** Sunsama's source counts and Linear's headers open the list they count.
5. **Details lead with what to do next.** Linear's project page puts the description and latest update above
   its properties.
6. **Empty means a next step.** HIG: "Provide clear next steps on any blank screens"; chat assistants (Raycast
   AI, Reflect) offer starter questions under an empty thread.
7. **Keyboard model.** Return is the primary action, ⌘K lists actions, J/K move, typing starts a search.

Patterns rejected because they break this app's rules: time-blocking, planning, snoozing or rescheduling (the
app would own or move items); importing items into an inbox (copies); progress rings or "inbox zero" rewards in
green (derived status, green not earned); bulk "done" on external items (external writes); AI Insert/Replace into
notes (only the reviewed T00 E draft gate is allowed); grouping mail by sender or Mail-style categories (needs an
owner decision, already logged).

## Implemented

- **Today, agenda against the clock** (pattern 1). `AgendaTiming` classifies today's timed events at the
  current minute (`TimelineView(.everyMinute)`): a past event's title and start time use `Theme.inkMuted`; the
  current one reads "Now" with an accent dot (the Calendar grid's current-time line is accent too); the earliest
  upcoming one reads "Next · in 25 min". All-day events get neither. VoiceOver appends "ended", "happening now"
  or "next, in 25 minutes". Presentation only; the shared `AgendaEventRow` takes an optional `timing` and the
  Calendar rail passes none.
- **Today, count tiles open their list** (pattern 4). `TodayStat.destination`: Events today opens Calendar; Due
  today, Overdue and Needs you open Open Loops. The tiles are chrome-less buttons with a hover fill; an inexact
  count still shows "—" with its reason.
- **Today, due rows use the Open Loops row anatomy** (pattern 2). A leading checkbox completes or reopens a local
  task (the same `TaskStore.toggle` as the old Complete button), then the title and date line, then the owner and
  its quiet native status. Reminders keep an empty column: they are still completed only on Open Loops, which
  asks first.
- **Open Loops, "Needs you" by urgency** (pattern 3). `NeedsYouGroup` splits the section, from the owner's own
  dates, into Overdue, Today, Upcoming, No date and Flagged mail, each under an unselectable caption with its
  count (a "+" on flagged mail when Mail's read was capped). Order inside a bucket is kept; the "Needs you" header,
  its count, the sidebar badge and keyboard triage are unchanged. The arrow keys skip the captions.
- **Projects, resume-first detail** (pattern 5). The detail now reads goal → Where you left off → Decisions and
  unknowns → Luuna → Repositories → Details (the facts, with the project note's path whole). Picking a project back
  up is the screen's job, so the record that names the next exact action comes before the metadata.
- **Projects, dated list rows** (pattern 2). Each project name has a quiet "Updated yesterday" line from its newest
  note's (or the project note's) file date, so active projects stand out while scanning. A file date, never a
  status; the path stays the tooltip and accessibility value.
- **Assistant, starter questions** (pattern 6). Under "No questions yet", "Try asking" offers What needs me today?,
  What's on my calendar today?, Where did I leave off on <the most recently updated project>? and Summarize today's
  note (two in the AI inspector). Choosing one only fills the question field and focuses it
  (`AppNavigation.assistantComposerFocus`); nothing is sent until the person asks, so the provider disclosure
  still comes first. The prompt, tools and session are unchanged.

## Proposed next (not built)

Each needs its own small change; none needs a new write.

1. **Open in source** (Akiflow's "O"): one key and context-menu item on Open Loops rows that opens the item in
   Reminders, Mail or Notes. Read-only routing back to the owner.
2. **Selection-driven inspector for Open Loops** (HIG panels, Linear): owner, native status, whole ID or path,
   dates and Open in source for the selected row, in the existing window inspector.
3. **Calendar rail "Upcoming"** (Fantastical): the next few days' events under the month rail.
4. **Notes daily-note stepping** (Craft, Obsidian): previous and next existing daily note (⌘[ / ⌘]) that never
   creates a note; an Outline tab beside Backlinks (Bear).
5. **Projects, Luuna tickets grouped by native status** with counts (Linear display options).
6. **Type to search** in the Notes and Projects lists (Things' Type Travel).
7. **Searchable shortcut overlay** from `KeyboardShortcutCatalog` (Notion Calendar, Things).

Considered and left: moving the vault line out of the sidebar foot (HIG advises against critical status at a
sidebar's bottom, but the 2026-11-26 shell decision placed it there and Today already shows a no-vault state);
a Display options popover for Open Loops grouping (worth it only once a second grouping is wanted).
