# Agent sessions and usage

One record of every AI coding agent session on this Mac, whichever terminal or app runs it, with:
- its live state,
- where it runs, so **Go to** can reach it,
- its token usage and cost per model.

The agents covered are:
- Claude Code: the CLI and the Claude desktop app's Code tab
- Codex: the CLI and the desktop app (`ChatGPT.app`, bundle `com.openai.codex`)
- OpenCode
- Pi
- omp

Daily Workspace shows the result in the Quick Panel:
- **Agents** and **Home**: live sessions.
- **Session board**: Return (or `l`, or a click) on a session opens its board; ⌘↵ still goes straight to the session, and Esc or `h` goes back. It shows:
  - live state and where the session runs;
  - tokens, cost, context fill against the model's window, cache hit rate, active versus wall time, and pace;
  - an activity graph;
  - the token mix with cost per class;
  - a per-model and per-thread breakdown (main conversation versus each sub-agent);
  - details: ids, process, how its state is known, transcript and size, and rate limits;
  - actions: Go to, open the workspace page, copy the session id, reveal the transcript.
- **Attention**: sessions waiting on you (a permission prompt or a question) from every agent that reports, alongside SketchyBar's OpenCode list. Agents seen in Kitty that report nothing are listed as "can't ask for attention yet".
- **Usage** (`daily show usage`): tokens and cost by agent and model, plus rate-limit windows.

## Attention notification

`QuickPanelSessionAttention` opens the panel on Attention when a session starts needing you.
- **When it runs:** from app launch, without polling. It wakes on `agentctl`'s Darwin notification and on FSEvents file events in `~/.claude/sessions`. Claude rewrites its registry files in place, so a folder watcher would miss those writes.
- **At launch:** attention that already exists never opens the panel.
- **Confirmation:** a new attention episode (session plus reason) must still be there after 2 s.
- **Already in front:** a session whose app (or exact Kitty window) is in front is checked again after 30 s, and opens the panel then if it's still waiting. You may be in that app but looking at another session.
- **Logs:** the `agents` log category records counts and decisions only.

The Claude Code registry does **not** list every session. Only some sessions write `<pid>.json`; every entry seen carries a Remote Control bridge id. A CLI session started without one wrote only its `.key` file. So the registry gives live state for the Claude sessions it lists, and **Claude hooks are what make attention cover every Claude session**. Verified:

1. With hooks loaded through `--settings` from a temporary file, a real permission prompt reached the store as `attention/permission`. The installed app logged it, confirmed it after 2 s, and opened the panel on Attention by itself.
2. After `agentctl install claude --apply`, a Claude desktop session that was already running reloaded `settings.json`: its permission prompt came in as attention, and `PostToolUse` set it back to running once the prompt was approved.

**Ending attention.** A permission prompt or question ends when the tool it guards runs, which is when `PostToolUse` fires (Claude and Codex). That hook fires on every tool call, so `agentctl` applies it only while the session is in `attention`: it checks the store read-only and otherwise writes nothing and wakes no reader. A denied prompt ends at the next `Stop`. For Claude sessions in the registry, the registry's own update ends it sooner.

## Principles

1. **State is pushed; counting is pulled.**
   - Only the agent knows it is waiting on you, so state comes from the agent itself: Claude's own session registry, hooks, or extensions.
   - Usage is always derived from each agent's own durable log, read incrementally. A missed hook only delays counting and never loses it; hooks just trigger a catch-up.
2. **No background service.**
   - Hooks and adapters call the short-lived `agentctl`; the app reads in-process.
   - There is no daemon and no OpenTelemetry listener. A listener would lose data whenever it was down, record nothing from before it was set up, and cover only Claude and Codex.
3. **The app only reads.**
   - Daily Workspace opens the store read-only.
   - It never runs `agentctl` or edits agent configs.
4. **Privacy by allowlist.**
   - From hooks and adapters, only ids, cwd, transcript path, model, event and reason codes, `tool_name` and `notification_type` are kept.
   - Environment: only `KITTY_WINDOW_ID`, `KITTY_PID`, `REX_BLOCK`, `REX_SESSION`, `TMUX_PANE`, `TERM_PROGRAM` and `__CFBundleIdentifier`, each format-checked.
   - Prompts, tool input, messages, titles and every other variable are dropped at decode time.
   - Titles are read live for display and never stored.
   - Other apps' databases are read by named column only.
5. **Never silently `unknown`.**
   - Each session shows one of: `running`, `attention(reason)`, `idle`, `ended`, `stale`, `no live status` (known only from its log), or `not reporting` (seen in Kitty, no adapter yet).
   - Each agent's coverage (`agentctl doctor`) is one of: `reporting`, `silent`, `awaiting-approval`, `not-installed`.

## Pieces

| Piece | Where | Role |
|---|---|---|
| `AgentSessionsCore` | `Sources/AgentSessionsCore/` | Schema, store, log parsers, Claude registry, process identity, merge, prices. Shared by both binaries; Foundation plus system SQLite3 and notify only. |
| `agentctl` | `Sources/AgentControl/`, installed by `scripts/install_agentctl.sh` | The only writer. |
| Store | `~/.local/state/agent-sessions/agents.sqlite` | SQLite in WAL mode, owned by `agentctl`, `0600` in a `0700` folder. |
| App source | `Features/QuickPanel/QuickPanelAgentSessions*.swift` | Read-only. Refreshes on the `app.dailyworkspace.agent-sessions.changed` Darwin notification and on changes to `~/.claude/sessions`. Never polls. |

`agentctl` commands:

| Command | What it does |
|---|---|
| `agentctl hook <claude\|codex>` | Called by hooks. Reads hook JSON on stdin; prints nothing, always exits 0, hard 800 ms deadline. |
| `agentctl event` | Called by the OpenCode, Pi and omp adapters. Reads contract v1 on stdin. |
| `agentctl scan` | Reconciles every log. Safe to repeat: a second run with no new bytes inserts nothing. |
| `agentctl list` / `usage` / `doctor` | Read-only reports; each has `--json`. |
| `agentctl stats <agent>:<session-id>` | The same statistics the session board shows; `--json`. |
| `agentctl install <agent\|all> [--apply]` | Adds this system's hooks or adapter. Prints the diff; writes only with `--apply`. |
| `agentctl uninstall <agent\|all> [--apply]` | Removes them, restoring the pre-install bytes when nothing else changed the file. |

`agentctl` installs as a versioned copy:
- The binary lives at `~/.local/libexec/agentctl/<version>-<commit>/agentctl`.
- `~/.local/bin/agentctl` is a symlink to it, swapped atomically.
- The two most recent versions are kept; `scripts/install_agentctl.sh --rollback` returns to the previous one.
- Hooks never call a binary inside the app bundle, so reinstalling the app can't break a running agent's hook.

## Where each agent's data comes from

| Agent | Live state | Usage |
|---|---|---|
| Claude Code (CLI and Code tab) | Its registry `~/.claude/sessions/<pid>.json` (`status`, `waitingFor`), with no install needed. Hooks add precision. | Transcripts `~/.claude/projects/**/*.jsonl`, `subagents/**` included. Deduplicated globally by `message.id`; `<synthetic>` skipped. |
| Codex (CLI and desktop) | Hooks in `~/.codex/hooks.json` (P4). | Rollouts `~/.codex/sessions/**` and `archived_sessions/`, `.jsonl` and `.jsonl.zst`. Rows come from `token_usage_record` keyed by `response_id`; older files use differences between `token_count` totals. Rate limits are read too. |
| OpenCode | Plugin (P5). | `opencode.db` `session_message`, read by named column and replaced on change. |
| Pi / omp | Extension (P5). | Session JSONL, keyed by `responseId`; omp `model_usage` side calls count as sidechain usage. |

Token classes are normalized because agents count them differently:
- Codex counts cached and cache-write tokens inside input, and reasoning inside output. Claude doesn't.
- The stored classes are: uncached input, cache read, short cache write (Claude 5m, OpenAI 30m), long cache write (1h / 12h), and output (reasoning included).
- Reasoning is also recorded on its own, as the part of output it accounts for.

## Cost

- **Pi, omp and OpenCode** record their own cost. It is used as is and labelled reported.
- **Claude and Codex** record none. Their cost is estimated from `PriceTable` at API list prices and marked `~` (API-equivalent):
  - The table is dated (`PriceTable.asOf`) and cites its sources.
  - It applies long-context tiers per request: Haiku 5.5 above 100K prompt tokens, OpenAI above 272K.
  - It applies fast-mode multipliers where published.
- **Unknown models** (for example the alias `sonnet`) show `—`, never $0.
- Subscription plans aren't billed per token, so estimates aren't charges.

## Store schema (v2)

Version 2 adds `session.context_window`, the window the agent records (Codex `model_context_window`). It's an in-place `ALTER TABLE`, and version-1 readers still read the store (`min_reader` 1). Claude's windows come from `ContextWindows`, a published table.

Tables:
- `session`: one row per agent session.
- `host`: the process behind a session. Its key is pid plus start time, which defeats pid reuse. `cardinality` is `one` or `many`: a shared server such as Codex's app-server or the OpenCode service never ties its pid to one session.
- `usage_event`: primary key `(agent, response_key)`.
- `log_file`: device, inode, offset, head hash and parser state per log.
- `db_cursor`, `rate_limit`, `heartbeat`.

Rules:
- `usage_event` is the lasting record: Claude deletes old transcripts and Codex archives rollouts. Migrations change it in place and never drop it.
- A newer schema is refused (`AgentStoreSchemaError.newerSchema`) rather than downgraded.
- The app shows a store it can't read as `unsupported`.
- Writers use short `BEGIN IMMEDIATE` transactions with `busy_timeout=250`.
- A log chunk and its new offset commit together, and only if the stored offset hasn't moved since it was read.
- A busy or broken store makes a hook write its sanitized event to `spool/`; the next writer applies it, oldest first, and removes an entry only once it is stored. On any storage error (busy, full disk, read-only) the entry and those after it stay for the next writer; only unreadable entries are dropped.
- A `PostToolUse` ends attention only for its own session and only while that session is still in `attention` (the condition is part of the `UPDATE`); otherwise it writes nothing. When entries are still queued after a drain, the hook queues its resolution behind them.

## Hooks and adapters

`agentctl install` writes them. It is the only thing that edits agent configs, and the app never does.

| Agent | File | What is added |
|---|---|---|
| Claude Code | `~/.claude/settings.json` | Async command hooks on SessionStart, PermissionRequest, PostToolUse, Notification (`permission_prompt\|elicitation_dialog`), Stop, StopFailure and SessionEnd |
| Codex | `~/.codex/hooks.json` | Command hooks (timeout 5 s) on SessionStart, UserPromptSubmit, PermissionRequest, PostToolUse, Stop, Interrupt and SessionEnd. Codex runs them only after you approve them in Codex's `/hooks`; `agentctl` never writes the trust hash. |
| Pi | `~/.pi/agent/extensions/agent-sessions.ts` | Extension, auto-discovered |
| omp | `~/.omp/agent/extensions/agent-sessions.ts` | Extension, auto-discovered |
| OpenCode | `~/.config/opencode/plugins/agent-sessions.ts` | Server plugin, loaded when the background service starts. `~/.config/opencode` links into the dotfiles-mac repo, so the file appears there untracked. |

How the files are changed:
- **Splicing, not rewriting.** JSON hooks are inserted as text after the existing groups, and every other byte stays, so Rex's hooks keep their index. Codex keys each hook's trust by `<file>:<event>:<group>:<hook>`.
- **Idempotent.** An event that already has an `agentctl hook` entry is left alone, and running install twice changes nothing.
- **Backed up.** Before the first write, the old bytes go to `~/.local/state/agent-sessions/install/<agent>-<ms>.bak` (`0600`), and `manifest.json` records the hash of the written file.
- **Exact undo.** If the file still has that hash, uninstall restores the backup byte for byte, or deletes a file that didn't exist before. If something else edited it since, only `agentctl`'s entries are removed (or its own adapter file).
- **Refusals.** A symlinked settings file, a file that isn't a JSON object, or an adapter path holding a file `agentctl` didn't write.
- **Atomic.** A temporary file in the same folder is renamed into place, and the file's permissions are kept.

The adapters are generated with the `agentctl` build, so they always match it. Each event `spawn`s `agentctl event` detached, wrapped so nothing can throw into the agent. Each sends ids, cwd, model, the session file and reason codes; never prompts, titles or tool input. A test runs every generated adapter under bun against fake agent APIs, with a recorder in place of `agentctl`.

Known agent behaviour:
- **omp** emits `tool_approval_*` events only when an extension listens. While one listens, omp turns off its speculative launch of local file reads ("active extension lifecycle handler"). That is the cost of omp approval attention.
- **omp RPC mode** exits on stdin EOF without `session_shutdown`. The session still shows as ended, because its host process is gone.
- **Pi** sends `agent_settled` (with `aborted` as reason `interrupted`) as the final idle event. `agent_end` may be followed by a retry.

## Adapter event contract v1

Adapters spawn `agentctl event` without blocking, on state transitions only, never per token. They write one JSON object to its stdin (64 KiB max):

```json
{"v":1,"agent":"pi","event":"agent_settled","session_id":"…","seq":42,"ts_ms":1795690000000,"pid":123,
 "cwd":"/…","model":"…","reason":"…","parent_session_id":null,"session_file":"/…/x.jsonl","adapter":"pi-ext@1"}
```

- Events with a mapped state:
  - OpenCode: `session.created`, `session.execution.started|succeeded|failed|interrupted`, `permission.asked|replied`, `form.created|replied|cancelled`, `session.deleted`.
  - Pi / omp: `session_start`, `agent_start`, `agent_settled`, `agent_end` (final on omp only), `ui_prompt_start|end`, `tool_approval_requested|resolved`, `plan_review_requested|resolved`, `session_shutdown`.
- Other events are kept as the native state with no state change.
- Unknown fields are ignored.

## Rollout

| Phase | Status |
|---|---|
| P0 spikes, P1 core and `agentctl`, P2 read-only app views | Built and verified |
| P3 Claude hooks | Installed 2026-11-26 with owner approval; verified live in a running desktop session |
| P4 Codex hooks | Installed 2026-11-26 with owner approval; waiting for the owner to approve them in Codex `/hooks` |
| P5 OpenCode, Pi and omp adapters | Installed 2026-11-26 with owner approval. Pi and omp verified by RPC-mode runs (no model call) against a temporary store; OpenCode loads at its next service start |
| P6 Attention and SketchyBar move from `/tmp/sketchybar-opencode-agents.json` to the store | Pending; old and new run side by side first |
| P7, optional | Claude status-line rate limits; mirroring state into Rex OSC 7501 and Kitty user vars |

## Verification

- `swift build && swift test`, plus both linters.
- Against this Mac's real logs, `agentctl scan` totals matched an independent Python count:
  - Claude, Codex, Pi and omp: token for token, with key-for-key agreement on Codex's 8,498 responses.
  - OpenCode: row for row.
- The second scan read only the 4 active files (57 KB) in 0.03 s and inserted only the new responses.
- A full first scan of 1.1 GB takes about 6 s in a release build.
