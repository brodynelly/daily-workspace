# Vault commands for an ADHD brain

The Assistant's slash commands (`/capture`, `/today`, `/next` …) and the vault tools behind them. Brody asked on 2026-12-02 for a suite of commands that can take full actions in his Obsidian vault, designed around how people with ADHD actually use note systems. This page has the research summary, what the Assistant could already do, the command and tool spec, and the safety boundaries. The loop is in [AGENT-RUNTIME.md](AGENT-RUNTIME.md). Writes, review and undo are in [DURABLE-AGENT.md](DURABLE-AGENT.md).

## Research summary

### Evidence

Most ADHD productivity advice is practitioner lore. These four findings have research behind them, and the design leans on them:

- **Put information where the work happens.** Barkley's model of ADHD as an executive-function disorder (1997) recommends putting information outside the head, at the moment it is needed. Working memory and the sense of time are the weak links.
- **One calendar and one task list, reviewed daily, with tasks broken into steps.** This is the core of Safren's modular CBT for adult ADHD. In a randomised trial, adding CBT to medication reduced symptoms more than medication alone. The protocol also notes that people drop systems once the novelty wears off.
- **If-then plans (implementation intentions).** "When X, I will Y" improved response inhibition in children with ADHD (Gawrilow & Gollwitzer).
- **Resumption cues after an interruption.** In a Microsoft Research study of developers (not an ADHD sample), automatic cues about recent activity roughly doubled how often people successfully resumed an interrupted task, compared with their own notes. People preferred a chronological view.

### Practitioner lore

These practices are widely reported but have not been tested in trials:

- Interstitial journaling (Ness Labs and Tony Stubblebine): a timestamped line at every switch.
- Top-3 daily plans.
- Shutdown rituals.
- Wins logs.
- Energy-based planning (Tiimo).
- Resurfacing old notes (Obsidian plugins such as Daily Random Note, Note Repetition and Daily Echoes).
- Short, low-shame weekly resets.

Body doubling has only one small preprint behind it.

### What people with ADHD report about Obsidian and other note systems

These reports come from Obsidian forum ADHD threads, Tiimo, ADDitude, CHADD and Goblin Tools:

- **Capture has to cost nothing.** Asking for a title, folder or tag at capture time is where systems die. One inbox, timestamps and the source filled in automatically, and voice or brain dumps that are saved before anything is sorted.
- **Triage goes in small batches.** A raw count of unprocessed items brings on shame and avoidance. "Good enough" filing works better than a perfect taxonomy.
- **The daily note is the hub.** It holds the plan, a running timestamped log, wins, and a shutdown with tomorrow's first step.
- **Starting is the bottleneck.** What helps is one next action rather than a list, a first physical step under two minutes, steps of 15 minutes or less (Goblin Tools' Magic ToDo), and asking whether the block is boredom or anxiety.
- **Time blindness.** What helps is clock times, elapsed time since the last log entry, timeboxes that end before the next event, and "last touched 12 days ago" taken from file metadata rather than from memory.
- **Out of sight is out of mind.** What helps is resurfacing forgotten notes, a "where was I" card when returning to a project, and stalled projects framed as a choice ("pause or resume?") instead of an alarm.
- **How systems fail.** Over-tinkering, too many folders and tags, overwhelming dashboards, and catch-up debt after a lapse. The assistant should do the organising and never ask Brody to design a taxonomy. It should cap lists at about 3 to 5 items, never shame with counts or overdue colours, keep every write small and reversible, and cite its sources.

### Sources

- Obsidian forum ADHD threads: forum.obsidian.md/t/adhd-and-obsidian/89491 and /12800, /12218, /36106.
- Ness Labs on interstitial journaling (nesslabs.com/?p=8470).
- CHADD and ADD.org on journaling.
- ADDitude on time perception and Dodson's interest-based nervous system.
- Barkley 1997 (Psychological Bulletin).
- Sprich, Safren et al. on modular CBT (PMC3874265).
- Safren's randomised trial (AJP 2010).
- Gawrilow & Gollwitzer on implementation intentions (Konstanz).
- Microsoft Research, "Evaluating cues for resuming interrupted programming tasks".
- arXiv 2509.12153 on body doubling.
- Tiimo on why productivity systems fail ADHD brains and on reset planning.
- Goblin Tools reviews.
- dsebastien.net, "Resurfacing in Obsidian".
- The Obsidian plugin pages for Daily Random Note, Note Repetition and Daily Echoes.

No peer-reviewed study of note-taking apps for ADHD was found. Everything specific to Obsidian, Logseq or Notion is user report.

## What the Assistant had before this change

The Assistant had:

- Six read tools: notes search and read, open loops, projects, agenda.
- Three write tools behind the approval policy: create, exact-text edit, append.
- Memory.
- Routines.

It had no way to:

- Find the daily note without guessing its path. The prompt even forbade guessing.
- List a folder or see how old notes are.
- Add under a heading. That was an edit, so it always went to review.
- Capture in one step.
- Follow a repeatable routine without Brody typing a long prompt each time.

## Tools added

The read tools are offered by default. The write tools are offered only when Settings → AI → Agent allows vault writes. Settings → AI → Runtime can switch any of them off.

| Tool | Kind | What it does |
| --- | --- | --- |
| `get_daily_note(day?)` | read | The daily note at the path Brody's daily-note settings give (`.obsidian/daily-notes.json` or the app's custom setting). Says `exists: false` instead of guessing. |
| `list_notes(folder?, sort?, modified_within_days?, limit?)` | read | Paths, titles, `age_days`, sizes and subfolders, from file metadata. It never reads note text. Sort is `recent`, `oldest` or `name`. Reports `incomplete` when part of the vault couldn't be listed. |
| `get_backlinks(path, limit?)` | read | Notes that link to a note (wikilinks or Markdown links), with a snippet around the link. Reports `incomplete` when part of the vault couldn't be read, and fails when none of it could. |
| `resurface_notes(query?, min_age_days?, limit?)` | read | Notes untouched for 30 days or more by default, in a shuffled order that stays the same all day and changes the next day. Returns an opening snippet with front matter skipped. |
| `capture(text, destination?)` | write | One timestamped bullet per line (`- 09:30 …`, keeping `- [ ]`). `inbox` adds to `<inbox>/<YYYY-MM-DD> captures.md`, creating it if needed. The inbox is the first auto-apply folder, `00-inbox` by default. `daily` adds under `## Log` in today's daily note, which is created from Brody's template if missing. The app supplies the time, day and path, never the model. |
| `add_under_heading(path, heading, text)` | write | Adds lines at the end of a heading's section, skipping front matter and fenced code. A missing heading is added at the end together with the text. It never changes existing text, and a heading that appears twice is refused. Only today's daily note may be created by it (from Brody's template); any other note must exist. |

Both write tools go through `VaultChanges` as a new request, `.insert`. A new change kind, `VaultChange.Kind.insert`, means "lines added inside a note". The approval policy treats it like an append:

- It is applied at once only inside the auto-apply folders.
- It waits for review if it adds a link or goes past the per-run cap.
- It is never undone by deleting a note.

`NoteSections.inserting` works on UTF-8 offsets, so every existing byte (including CRLF endings and a missing final newline) is kept. A test checks that `LineDiff.removed == 0`.

## Commands

Brody types `/name arguments` in the Assistant page (the **Commands** menu inserts one) or in the Quick Panel AI chat (`/` lists them). Routines can use a command as their prompt, for example `/today` at 08:00 and `/shutdown` at 17:30.

The chat shows the command exactly as typed. The model receives the command's playbook, the shared house rules and the arguments, all in the user turn. The cached system prompt and tool list never change, so a command can do nothing that Brody couldn't ask for in words.

| Command | Writes | Practice it supports |
| --- | --- | --- |
| `/capture text` | inbox | Zero-friction capture. Asks nothing and replies in one line. |
| `/dump text` (`/brain-dump`) | inbox | Brain dump. Saves every item first, then sorts them into Now (≤3), Later, Someday and Reference. |
| `/log text` | daily `## Log` | Interstitial journaling. Says how long it has been since the last entry, then asks "What's next?" |
| `/win text` | daily `## Wins` | Wins log. |
| `/today` (`/plan`) | daily `## Plan` | Agenda plus a top 3, time-blocked with a 25% buffer and breaks. Gives a first step under 2 minutes. |
| `/next feeling` (`/now`) | — | One next action, cited, with a first step under 2 minutes and a timebox that ends before the next event. |
| `/focus task minutes` | daily `## Log` | Logs the focus block's start and end clock time, gives the first step, and says "/log when you stop". |
| `/breakdown task` | — (saves on request) | 3 to 8 steps of 15 minutes or less, the first under 2 minutes, plus an if-then plan. |
| `/triage n` | — (copies on request) | Five oldest inbox notes, each with one suggested home and one action. Never counts or mentions what is left, and never moves anything. |
| `/shutdown` (`/eod`) | daily `## Shutdown` | Done (wins first), at most 3 open threads framed as choices, and tomorrow's first step. |
| `/weekly` | new inbox note | 15-minute reset: wins, what he worked on, loose ends, stalled projects ("pause or resume?"), top 3 for next week. |
| `/resume project` (`/where`) | — | A "where was I" card with when it was last touched, where it stands, the next action and a 5-minute re-entry step. |
| `/recent days` | — | Notes touched lately, grouped by day. |
| `/resurface topic` | — | Three forgotten notes, each with a reason it might matter now. |

Every playbook shares the house rules:

- Lead with one thing.
- No list longer than 3 items unless asked.
- No backlog guilt, "overdue", or counts of undone work.
- Clock times and ages come from tools.
- Say "applied" or "waiting for review" for every write.
- Offer text to paste when writes are off.
- Never move, rename, delete or reorganize anything.
- Never treat old checkboxes as tasks.
- Never touch tasks, events, Reminders, Luuna/Missions or Org.

## Ideas from the research not built here

These came up in the research but were left out:

- **Estimate-versus-actual multipliers.** These need a structured log format first. `/focus` and `/log` lay the groundwork.
- **Energy check-ins.** `/next` takes "how you feel" as free text instead.
- **A "stay with me" body-doubling mode.** It would need app-driven check-ins outside a question.
- **Automatic resurfacing in Today.** Today should not show model output as status. Use a `/resurface` routine instead.

## Files

| Area | Files |
| --- | --- |
| Pure logic (DailyCore) | `Agent/NoteSections.swift`, `Agent/VaultCapture.swift` (capture layout, `StableShuffle`), `Agent/VaultCatalog.swift` (listing, resurfacing, ages) |
| Tools | `Assistant/Tools/AssistantTools.swift`, `AssistantToolRunner+Agent.swift`, `WorkspaceAssistantContext+Vault.swift` |
| Writes | `Agent/AgentWorkspace.swift` (`.insert`, `DailyNoteTarget`), `Agent/VaultChanges+Text.swift` |
| Commands | `Assistant/Commands/AssistantCommand.swift`, `AssistantCommand+Catalog.swift` |
| UI | `Assistant/Views/AssistantComposer.swift` (Commands menu, command hint), `QuickPanel/AI/QuickPanelAIPopup.swift` (`/` list) |
| Tests | `DailyCoreTests/VaultCommandsCoreTests.swift`, `DailyWorkspaceTests/AssistantVaultCommandsTests.swift` |
