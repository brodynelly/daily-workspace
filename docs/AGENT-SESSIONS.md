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
- **Usage** (`daily show usage`): tokens and cost by agent and model, plus rate-limit windows.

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

## Store schema (v1)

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
- A busy or broken store makes a hook write its sanitized event to `spool/`; the next writer applies it.

## Adapter event contract v1

Adapters spawn `agentctl event` without blocking, on state transitions only, never per token. They write one JSON object to its stdin (64 KiB max):

```json
{"v":1,"agent":"pi","event":"agent_settled","session_id":"…","seq":42,"ts_ms":1795690000000,"pid":123,
 "cwd":"/…","model":"…","reason":"…","parent_session_id":null,"session_file":"/…/x.jsonl","adapter":"pi-ext@1"}
```

- Events with a mapped state:
  - OpenCode: `session.created`, `session.execution.started|succeeded|failed|interrupted`, `permission.asked|replied`, `form.created|replied|cancelled`, `session.deleted`.
  - Pi / omp: `session_start`, `agent_start`, `agent_settled`, `agent_end` (final on omp only), `ui_prompt_start|end`, `tool_approval_requested|resolved`, `plan_review_requested`, `session_shutdown`.
- Other events are kept as the native state with no state change.
- Unknown fields are ignored.

## Rollout

| Phase | Status |
|---|---|
| P0 spikes, P1 core and `agentctl`, P2 read-only app views | Built and verified |
| P3 Claude hooks | Pending owner approval of the config diff |
| P4 Codex hooks | Pending owner approval; the owner then approves them in Codex `/hooks`. `agentctl` never writes Codex's trust hash. |
| P5 OpenCode, Pi and omp adapters | Pending owner approval |
| P6 Attention and SketchyBar move from `/tmp/sketchybar-opencode-agents.json` to the store | Pending; old and new run side by side first |
| P7, optional | Claude status-line rate limits; mirroring state into Rex OSC 7501 and Kitty user vars |

## Verification

- `swift build && swift test`, plus both linters.
- Against this Mac's real logs, `agentctl scan` totals matched an independent Python count:
  - Claude, Codex, Pi and omp: token for token, with key-for-key agreement on Codex's 8,498 responses.
  - OpenCode: row for row.
- The second scan read only the 4 active files (57 KB) in 0.03 s and inserted only the new responses.
- A full first scan of 1.1 GB takes about 6 s in a release build.
