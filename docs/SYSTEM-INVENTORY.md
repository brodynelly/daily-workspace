# System Inventory

> Implementation inventory, 2026-11-13: Luuna/Missions owns project work and project notes hold context; Org personal actions remain external to this app by owner choice. T00 B/E approve only individually reviewed Markdown saves, not Org, Luuna or automation writes. Built code is not live-runtime or model qualification.

The named parts of Daily Workspace. Read with [ARCHITECTURE.md](ARCHITECTURE.md) for code boundaries and [`AGENTS.md`](../AGENTS.md) for agent rules. This inventory distinguishes implemented paths from separately gated proposals; it does not certify tests that have not been reported by the integration owner.

## 0. The one-line system

**Daily Workspace is one Mac window over Calendar, Reminders, native Luuna project work, the app's local tasks and the selected Obsidian vault; each item keeps its source and native status. Org is deliberately not an app source.**

Remove-the-AI test: navigation, open loops, calendar, notes and capture keep working without a model. That is deliberate: the federated view must stay useful when the Assistant, the network or Luuna is unavailable. What the AI adds is grounded questions across all sources and a drafted restart record at the end of a project session. Without it, the restart loop below still works by hand, only slower. The compounding asset is the restart ledger, not the model.

## 1. The closed loop

> **When Brody resumes or closes a project session, the app captures a reviewed restart record — the sources read (path + hash + observed time), the decision made and the next exact action — so the next resume of that project, and the Assistant's context for it, starts from verified state instead of a cold re-read.**

- Capture: the Assistant may draft from notes opened, cited native project tickets and today's agenda. Brody edits and accepts; the app ledger is not written until acceptance.
- Store (built): app-owned `RestartLedger` in `~/.config/daily-workspace/`. Publishing an accepted record to project `notes/` is a separate proposal, not a live write adapter.
- Return arrow (built): Projects shows the latest accepted record first; Assistant project context loads it and checks for changed source hashes.
- Name in the UI: the screens call the record **Where you left off** (the Projects detail and the Assistant's conversation details). The ledger, its file and its code keep the name restart record.
- Return arrow traced? Code exists; test/live-model qualification must be reported separately.

## 2. Sources of truth (owner decisions, 2026-11-12–13)

Daily Workspace is a **unified interface, not a task store**. Every item keeps its owner. The app shows the source and the native status, and routes actions back.

| Kind of item | Owner | Built access in the app | Native status / pending boundary |
| --- | --- | --- | --- |
| Personal actions | Org, outside Daily Workspace | No app adapter, read or write | Existing Org data remains untouched; no migration into `tasks.json`. |
| Project issues and plans | Luuna/Missions | Read-only fixed-argv `~/.local/bin/lu … --json`: board, tickets, ticket detail, project and all-project Home, project identity/components | Ticket native ID/status if present, board's native lane; a run's `completed` state is **not** ticket closure. No Luuna writes approved. |
| Coordination context | Visible project notes linked to native IDs | Read project Markdown | Source context, not a ticket or action merely because a checkbox appears. |
| Repository work | The repo's established tracker (Luuna Missions where applicable) | Native Luuna work for an explicitly bound project; no separate generic tracker reader | Do not infer status from a checkout, Markdown checkbox or Luuna run. |
| Readable context, decisions, restart notes | Project Markdown in `01-projects/<project>/` | Read/open in editor, app-owned accepted restart ledger | n/a; historical checkboxes are **not** tasks. |
| Calendar events | Apple Calendar (EventKit) | Existing read + user-initiated edit; QuickPanel read-only today/next-event snapshot | EventKit, with distinct denied/unavailable states. |
| Reminders | Apple Reminders (EventKit) | Existing read, add, complete | EventKit. |
| Mail metadata | Apple Mail (Apple Events) | Read-only flagged/unread message subject, ID, native state **only after explicit opt-in** | Native state shown in Mail's own words, "Flagged" or "Unread". A read stopped at 100 messages is partial: the UI says "100+" and that it was capped, never a bare count. No message body/headers, no Assistant exposure; revoke and clear on opt-out/failed recheck. |
| App-local tasks | `tasks.json` (`~/.config/daily-workspace/`) | Preserved existing edit/persist | Local; no migration approved. |
| Agent sessions and usage | Each agent (Claude Code, Codex, OpenCode, Pi, omp): its live registry, hooks/adapters and its own logs; indexed by `agentctl` into `~/.local/state/agent-sessions/` | Read-only store and Claude registry in-process; QuickPanel Agents, Home and Usage | Native state kept beside the normalized one; unknown stays unknown, log-only sessions show "no live status"; costs labelled reported vs estimated ([AGENT-SESSIONS.md](AGENT-SESSIONS.md)). |

T00 B and E were separately approved on 2026-11-13 for user-reviewed Markdown capture and cited Assistant note drafts. Org was removed from app scope; Luuna writes, scheduled external actions and `tasks.json` migration remain unapproved. Vault ownership rules are unchanged.

## 3. Information architecture (sidebar: 7 → 6)

| Screen | Built contents and owner | Replaces |
| --- | --- | --- |
| **Today** | The date with a count strip · Apple Calendar agenda · local tasks and Reminders due today · today's daily note · capture with an explicit destination · project blockers. Undated Luuna/Mail work is not assigned a fabricated due date. | Today |
| **Projects** | Project list beside the detail: project hubs, decisions and the accepted restart record (shown as "Where you left off"); bound Luuna native board, tickets, detail and Home shown read-only with source state and observed time. | — |
| **Open Loops** | A source strip (each source's state and its one fix), then "Needs you" (local tasks, Reminders, flagged Mail), then unread Mail grouped by subject (presentation only, never a status). Each row keeps its source, native status, observed time and owner action. Native Luuna tickets appear in Projects. | Tasks, Reminders |
| **Notes** | Note list (Today, Recent, Projects, search results) beside the editor, preview, backlinks in the window inspector, vault search in the list (⇧⌘F, also ⌘K) under the exclusion policy | Notes, Search |
| **Calendar** | EventKit week grid and day agenda, user-initiated event editing; without access the grid stays laid out under a bar that names the fix | Calendar |
| **Assistant** | A chat with cited answers over permitted sources, restart drafts, vault changes under the selected approval policy, saved chats, memory and user-created routines; conversation details in the window inspector. Mail and Org excluded. | AI Chat |

The main window is a native macOS shell ([proposals/native-ui-overhaul.md](proposals/native-ui-overhaul.md)): a sidebar of the seven screens with Settings and the vault line at the bottom, the unified window toolbar and one inspector column. It changes no owner, status or write gate. The sidebar badge on Open Loops appears only when its count is exact; a source that is not read yet, failed, refused or capped hides it rather than showing a wrong number.

**QuickPanel** is a separate reusable app panel, not a seventh workspace screen: routes for sessions, files, projects, workspaces, attention, system, music and a read-only Calendar snapshot (today's events and next upcoming event). File → Quick AI Chat opens the shared contextual Assistant. The `daily` control executable sends allowlisted JSON commands over a same-user Unix socket in `~/Library/Caches/DailyWorkspace/`; it cannot send arbitrary tools, paths or commands. Clipboard-count feedback and Kitty border are opt-in. The generated app bundles a decoded, SHA-256-verified VGA font via `scripts/bundle.sh`; `BundledFonts.vgaName` registers it once, with a fallback when unavailable. Visual parity requires a separate smoke pass.

Settings is an in-window destination, not a seventh screen or second window. The searchable Keyboard tab stores per-action shortcut overrides in app-owned `settings.json`; system/typing keys and conflicting bindings are rejected. Only the scoped main-window and focused QuickPanel receive local shortcuts, with Carbon registration reserved for explicit global capture.

The `?` shortcut or the Ask AI toolbar toggle opens a contextual right-side Assistant on every screen except the Assistant screen itself (and never over Settings); F1 opens the keyboard reference. Its shared conversation stays in memory across navigation. Only an explicit Ask sends the current page focus (selected Calendar day or an eligible selected project/note identifier) along with the question. Focus is not evidence; read-only tools verify the source, and excluded notes and Mail remain outside the Assistant.

## 4. The Brain (reasoning)

| Role | Model | Why | Fallback |
| --- | --- | --- | --- |
| Assistant (Q&A over sources, restart drafts) | `claude-opus-5-5`, adaptive thinking, effort set explicitly per route (`low` for chat, `medium` for restart drafts), streaming | Current default Claude model; strong tool use over long context | Server-side `fallbacks: "default"` for refusals; for outages, the deterministic views (the Assistant shows "unavailable"; nothing else depends on it) |

- **Transports (updated 2026-11-13):** `AnthropicClient` uses the Anthropic Messages API directly, retaining Anthropic adaptive thinking, caching, structured drafts and tool-use replay. `OpenRouterClient` uses OpenRouter's Messages-format endpoint with bearer-key authentication, tool streaming, and a provider-neutral request body. Non-Claude OpenRouter models may not support all tool or JSON features; OpenRouter restart drafts request JSON in the prompt and are validated before review. Keys/model IDs are separate, provider changes clear the transcript, and the Assistant stays off by default. The old text-only `ChatTransport` is not restored. Claude subscription OAuth is not offered inside a third-party app: do not extract or intermediate Claude Code/Claude.ai credentials. No live provider-key qualification is implied by scripted tests.
- Model choice and any cheaper tier are Brody's call, configured in Settings → AI. Nothing downgrades automatically.
- Forced `tool_choice` (`any`/`tool`) is rejected on this model: use `auto`, `strict: true` tools and the prompt.
- Determinism: no model output is ever the source of a status, an owner, a path or a date (see §8).

## 5. Memory (what it knows)

| Layer | What it stores | Tech | Refresh |
| --- | --- | --- | --- |
| Agent master files | Rules for agents building this app | `AGENTS.md` (+ `CLAUDE.md` → `@AGENTS.md`) | A line per session in the decisions log |
| Assistant system context | App rules (§8) + the vault's root `AGENTS.md` (read-only, hash recorded) | Frozen system prompt; cached prefix | On vault switch or `AGENTS.md` hash change |
| Vault retrieval | Note text for search, backlinks and `read_note` | `VaultIndex`: lexical, in memory. The **exclusion policy runs before any read** (§8.5) | On activation / Refresh; reports incomplete traversal |
| Source observations | Opted-in Mail metadata, native Luuna project/tickets/board/Home, EventKit items, `tasks.json` | `OpenLoopsStore` owns local/Reminders/Mail; `LuunaStore` and `LuunaWorkStore` own CLI projections, scoped to selected runtime/project. Mail clears on opt-out or failed permission recheck. | Activation/explicit refresh and vault/connection changes; last success retained for non-Mail sources. |
| Associations *(built)* | Hub ↔ checkouts ↔ optional Luuna project | App registry in `~/.config/daily-workspace/`; host access and tokens stored separately | Explicit user edits to app-owned association only. |
| **Restart ledger** *(the loop)* | Accepted restart records with source hashes | App store in `~/.config/daily-workspace/` | Append on acceptance |
| Chat transcript | Current conversation | Append-only transcript with an optional AES-GCM sealed archive and Keychain key | Saved around each question when enabled. Expires under the selected retention policy or on explicit deletion. |

There is no vector store in phase 1. About 2,700 notes with lexical search plus `read_note` is enough. Revisit if answer quality says otherwise.

## 6. Planning (how the Assistant decides)

- Pattern: one manual tool-use loop in Swift (`stop_reason == "tool_use"` → run tools → append results in **one** user message → repeat).
- Guardrails: at most 8 tool rounds per turn (1–20), a per-request output-token cap, a 300-second stream idle timeout (adaptive thinking can pause output for minutes), Stop cancels. `refusal`, `max_tokens` and `model_context_window_exceeded` stop reasons are checked before any tool runs.
- Runtime layer (2026-11-26, see [AGENT-RUNTIME.md](AGENT-RUNTIME.md)): limits live in `assistantRuntime` in `settings.json` (Settings → AI → Runtime), clamped on load. Transient model failures retry with the Anthropic SDK policy (2 retries, `min(0.5·2ⁿ, 8)` s with jitter, server `retry-after`/`x-should-retry` honored, never after anything streamed). Each tool call has a deadline (30 s) reported to the model as "unknown, not empty", and each result a size budget (100,000 bytes) with a narrowing hint. Tools can be turned off but never added; a tool change starts a new conversation. Content-free run events (`AgentRunEvent`) feed observers, the run summary and one public log line of counts and timings. Token usage is shown per answer.
- Human-on-the-loop: Brody asks; the Assistant answers with record IDs and paths it can cite.
- **Vault approval and human review.** The Assistant submits eligible Markdown changes to the review queue. The selected policy governs automatic creates and appends. Edits, links and embeds, and proposals above the run cap always await review. Users also confirm cited drafts in Notes and choose whether to accept app-owned restart records.
- Prompt-cache order: tools (fixed, sorted) → system (app rules + vault `AGENTS.md`) → messages. Volatile data (today's date, observations) goes after the last cache breakpoint. Mid-conversation operator notes are appended as system messages, never by editing earlier turns.

## 7. Tools

### Assistant tools (read-only except the vault change and memory tools)

| Tool | What it does | Blast radius if it misfires | Gate |
| --- | --- | --- | --- |
| `search_notes(query, limit)` | Lexical search over non-excluded notes; returns paths + snippets | Note text leaves the Mac for the API provider | Assistant must be enabled explicitly; sent paths are listed in the turn |
| `read_note(path, max_bytes)` | Reads one note | Same; refuses excluded paths and anything outside the vault | Path resolved by `NoteVault.resolve` |
| `list_open_loops(source?, project?, status?)` | Federated `OpenLoop` rows | Read-only | — |
| `list_projects()` | Bounded eligible vault hub inventory with citeable paths and source state | Hub metadata leaves the Mac for the API provider | Requires an available selected vault |
| `get_project(slug)` | Hub summary, checkouts, native project records, latest restart record | Read-only | — |
| `get_agenda(day)` | EventKit events for a day | Event titles leave the Mac | Needs Calendar permission |
| `create_note` / `edit_note` / `append_to_note` (2026-11-26) | Propose a vault Markdown change through `VaultChanges` | One visible, in-scope note in an existing folder; never a delete, rename or move | Approval policy in Settings → AI → Agent; edits, links and anything past the per-run cap always reviewed; conflict-checked; undo; hash-only journal. See docs/DURABLE-AGENT.md |
| `memory` (2026-11-26) | Anthropic memory-tool commands over app-owned `/memories` | Files in `~/.config/daily-workspace/agent/memories` only | Settings → AI → Agent → Memory |

### App adapters (deterministic, no model)

| Adapter | Read/write | Blast radius | Gate |
| --- | --- | --- | --- |
| `NoteVault` (existing) | Load / atomic save / append | A vault note | The six vault-safety invariants in `CONTRIBUTING.md` |
| `TaskStore` (existing) | `tasks.json` read/write | Local tasks | Save-then-update (existing) |
| Calendar / Reminders (existing) | EventKit read + user-initiated writes | The user's Apple accounts | System permission + explicit UI action |
| `VaultNoteReview` (approved B/E) | Explicitly previewed Markdown creation or snapshot-checked save | One selected visible note | Selected security-scoped vault, allowed scope, existing parent, exact path and separate confirmation; open notes save through `NoteDocument`. The cited Assistant draft is transferred into Notes for the user to review; no model write tool. |
| `LuunaCLIReader` (built) | **Read-only** fixed `lu … --json` argv: `health`, `projects`, `project`, `components`, `board`, `tickets`, `show-ticket`, project/global `home`, `runs --project`, `run <id>` | No external writes | Absolute `~/.local/bin/lu`; validated loopback origin and Keychain token passed in environment; bounded output/time, no shell; project/origin binding and stale-response checks. The installed launcher honors `LUUNA_NO_AUTO_START=1` and refuses stopped runtimes without building/starting; other launchers must implement the same contract. Removed HTTP client and Seeds/Plot parsers are not live. |

| Mail metadata reader (built) | **Read-only**, opt-in Apple Events | Message subjects/IDs on this Mac | Fixed script, no message bodies or headers; disabled by default, no Assistant tool access, clears on opt-out or failed recheck. |
| `DailyNoteResolver` | Reads `.obsidian/daily-notes.json` | Wrong path means a note in the wrong place | Refuses unsupported format tokens; never falls back to the vault root. |
| `AgentTransport` | HTTPS to the model API, only if enabled | Cost; selected text leaves the Mac | Key in Keychain; explicit enable; per-turn caps; bounded `RetryingAgentTransport` retries; per-answer token counts. |

T15 read-only boundary: bound-project `lu runs --project <p> --json` and selected `lu run <r> --json` are projected in Assistant and Quick Panel Agents (alongside existing QAP rows). Native run state is kept distinct from ticket state. `LuunaRunFollower` streams bounded incremental `lu follow --after … --json` events, retaining the last complete sequence for reconnect and discarding foreign run/project IDs. Run start/cancellation and external writes were declined under T00. Live-runtime qualification remains separate from scripted coverage.

## 8. Fallbacks: answers that must never be wrong

1. **Daily-note path.** Comes from `.obsidian/daily-notes.json` (`folder`, `format`, `template`) through deterministic Moment-format rendering in `DailyCore` (`YYYY MM MMM DD dddd` among supported tokens). Unsupported tokens refuse; never write to the vault root as a fallback.
2. **Status and ownership.** Luuna ticket native status/board placement and local/Reminders states come from their owning observations, not model prose. A run's `completed` state is not ticket closure. Org remains external. Markdown checkboxes are not current tasks.
3. **Source state.** `unsupported`, `unauthorized`, `unavailable`, `uninitialized`, `refused`, `partial/stale`, `empty` and `populated` are distinct UI states. An inaccessible folder is never shown as "nothing to do". Results from an old vault, project or connection are discarded.
4. **Capture.** The destination is always explicit. "Captured" appears only after a durable local save. An external handoff that isn't confirmed shows as *Draft — not submitted*.
5. **Exclusions before reads.** Hidden and `_`-prefixed paths, `04-archive/`, `templates/`, `00-inbox/automation/`, raw ingest, nested repositories, and generated boards (for example `01-projects/nas/operations/*-board.md`, which alone holds about 1,600 alert checkboxes) are skipped before any content is read. Incomplete traversal is reported. Notes search and Backlinks read only through this scope (`VaultIndex.scan(root:scope: .standard)`, guarded by `SearchScopeTests`); before the native UI overhaul they used an unscoped scan.
6. **Assistant claims.** Tool results carry owner IDs and paths for citation; scripted fixture answers are pinned separately. Live-model answer quality has not been qualified.
7. **Vault safety.** The invariants in `CONTRIBUTING.md` hold for every write, including future adapters.

## 9. Agents

The interactive Assistant uses deterministic source adapters and a reviewed vault write queue. User-created routines use a sibling Assistant session with the same tool and approval policy, one run at a time while the app is open.

## 10. Evaluation and safety

- Before enabling the Assistant by default: `AssistantGoldenSetTests` runs scripted questions against a **synthetic fixture vault** (`Tests/Fixtures/vault/`, no real notes), plus synthetic native Luuna ticket/run cases. Cases cover local/Reminders statuses, restart hashes, exclusions, historical checkboxes and unavailable Calendar. Fixture tests are not a live-model evaluation.
- Privacy: the Assistant is off until enabled; opted-in Mail remains excluded from Assistant tools. Logs must not contain note text, chat or keys.
- CLI qualification against an installed, running Luuna build and a separate consented real-model evaluation remain pending; fake reader/scripted fixture coverage is not live-runtime certification.

## 11. External dependencies and risks

| Dependency | Used for | Single point of failure? | Mitigation |
| --- | --- | --- | --- |
| Model API | Assistant only | For the Assistant only | Every other screen is deterministic |
| EventKit | Agenda, Reminders | No | Permission-denied state; notes and tasks unaffected |
| Vault bookmark | Notes, reviewed Quick Notes/Inbox capture and project-context reads | Yes, for vault-backed views | Re-authorize state and no write after an unavailable/changed vault |
| Luuna ticket contract | Native project work | No | Built read-only CLI JSON with fixed argv and runtime/project binding; distinguish source failures and missing native status. Installed-runtime qualification is separate. |
| Luuna runtime | Project/board/ticket/Home panels | No | Optional; hub context stays usable, last observation is timestamped; the app never starts the runtime. |
| Mail Automation | Opted-in Open Loops metadata | No | No access until opt-in; absent permission is not an empty inbox, subjects are cleared on failed recheck/opt-out and never reach Assistant. |

## 12. Delivery increments

| # | Outcome | Status and boundary |
| --- | --- | --- |
| 0 | `DailyNoteResolver` + Moment tokens; capture and Today use the configured daily note | **Built** 2026-11-12. |
| 1 | IA 7 → 6; Projects hubs and Open Loops across Local + Reminders, native project views and opt-in Mail | **Built**. Org/Seeds/Plot readers retired; no external owner migration; `tasks.json` unchanged. |
| 2 | Assistant v1: `AgentTransport`, read-only tools and app-owned accepted restart ledger | **Built**, off by default. Scripted fixture outcomes and hands-on model run have not been reported here; never mistake synthetic responses for model validation. |
| 3 | Association registry + CLI read-only health, projects, components, native board/tickets/detail/Home (T13/T14/T27) | **Built code**. Fixed-argv `~/.local/bin/lu … --json` is the sole production Luuna transport; HTTP client retired. Live-runtime qualification remains separate. No-auto-start depends on the selected installed launcher honoring `LUUNA_NO_AUTO_START=1`. |
| QuickPanel | Reusable panel + `daily` control executable and private same-user socket; opt-in integrations; read-only Calendar snapshot | **Built code**. Calendar permission/next-event state and font fallback do not constitute a new source owner. |
| T15 read-only | Native run list/detail and bounded follow events in Assistant and Quick Panel Agents | **Built code with scripted tests, not qualified against a live runtime**. `LuunaRunFollower` streams incremental CLI output and resumes at the last complete sequence; run start/cancellation were declined. |
| 4 / T00 | Reviewed Quick Notes/Inbox Markdown capture and cited Assistant draft saves | **B/E approved and implemented** with exact-path preview and conflict guards. Org removed from app scope; Luuna writes and automation were declined, and no `tasks.json` migration was approved. |

## 13. Open questions and logic debt

- Long-term relationship between `tasks.json` and the external owners (proposal pending).
- `VaultIndex` keeps all note text in memory; fine at about 2,700 notes, revisit if the vault grows a lot.
- Saved chat retention and Keychain/error handling have follow-up verification items in the [reliability audit](audits/2026-11-28.md).
- A stray `2026-11-12.md` sits in the vault root from the template bug. Brody decides whether to delete it; the app never deletes vault files.
