# AGENTS.md

> Owner update, 2026-11-13: Luuna/Missions owns project issues and plans; project notes hold context and coordination. Org owns personal actions outside Daily Workspace; the owner removed all Org app routing without migration. T00 B and E approve only individually reviewed vault Markdown saves. This does not approve Luuna or Org app writes, scheduled jobs or publication.

Daily Workspace is a native macOS app (Swift, SwiftUI + AppKit): one window over the systems that already own Brody's day. It shows each item with its source and native status, routes every action back to its owner, and helps resume a project from verified context. Claude Code and Codex both work in this repo; this file is the shared brief.

## Docs

This file holds the commands and the rules every change keeps. Read the doc for the area you are changing:

- [docs/DESIGN-SYSTEM.md](docs/DESIGN-SYSTEM.md): the app's two visual systems, theme tokens and shared components.
- [docs/AGENT-RUNTIME.md](docs/AGENT-RUNTIME.md): how the Assistant runs a question, its limits and how to extend it.
- [docs/DURABLE-AGENT.md](docs/DURABLE-AGENT.md): Assistant vault writes, memory, saved conversations and routines.
- [docs/VAULT-COMMANDS.md](docs/VAULT-COMMANDS.md): the Assistant's slash commands and the vault tools behind them.
- [docs/AGENT-SESSIONS.md](docs/AGENT-SESSIONS.md): agent sessions, usage and `agentctl`.
- [docs/DECISIONS.md](docs/DECISIONS.md): the owner's dated decisions; search it before changing an area.

## Commands

```sh
swift build && swift test
swift format lint --strict --recursive Sources Tests Package.swift
swiftlint --strict
./scripts/build_and_run.sh --verify
```

Report the real exit status of `swift test`, not filtered output.

There is no CI (GitHub Actions were removed on 2026-12-06). Run these on Brody's Mac; a change made in the cloud, which has no Swift toolchain, is unverified until they pass there.

## Rules a newcomer would break by accident

**Ownership: the app is an interface, not a task store**
- Org remains the owner of personal actions outside this app; the owner explicitly opted out of routing Org through Daily Workspace. Luuna/Missions owns project issues and plans; visible project notes hold coordination; each repo's tracker owns its work. Do not read or write Org from the app or move its contents into `tasks.json`. Show every in-app item with its native source and status.
- Never copy an external item into `tasks.json` or any app store. `tasks.json` is preserved as-is: don't migrate, merge or reshape it without an approved proposal.
- Historical Markdown checkboxes are context, not current tasks. Never surface them as open loops or infer status from them.
- A Luuna run `completed` does not mean a task is closed. Never derive one owner's status from another's.
- External Luuna and Org writes are explicitly declined for this app. On 2026-11-13 the owner approved only T00 rows B (reviewed Quick Notes/Inbox Markdown capture) and E (Assistant-guided reviewed Markdown drafts) under their exact path, confirmation and conflict rules; declined C (Luuna writes) and D (scheduled automation). On 2026-12-05 the owner lifted C for one surface only: the Quick Panel Board may create, edit, close and reopen Luuna tickets (see Luuna below). On 2026-12-06 the owner also approved Settings → AI "Use this key in Luuna" (`lu auth set OPENROUTER_API_KEY`, key on stdin, explicit click only). Every other Luuna write and every Org write stays declined.

**The vault** (`~/github/brodynelly-brain`, chosen by the user through a security-scoped bookmark)
- Do not edit the vault's `AGENTS.md` or change task ownership rules from this repo.
- Daily-note paths come from `.obsidian/daily-notes.json`. Never guess a path and never write to the vault root.
- Apply the exclusion policy (`VaultScope`) before reading any content: archive, templates, generated automation, raw ingest, `_`-prefixed paths, nested repos and generated boards.
- Use the verified runtime CLI at `~/.local/bin/lu` for project work; do not restore retired tooling or use local component commands to bypass runtime policy.
- Never run direct component commands from an arbitrary vault directory; verify the selected existing store and source identity first.
- Every change that touches notes keeps the vault safety invariants:
  1. A note is saved as exactly the loaded bytes plus the user's edits. No normalization, smart quotes or line-ending changes.
  2. Saves are atomic, and they refuse to overwrite a file that changed on disk since it was loaded (`NoteVault.save(_:to:expecting:)`).
  3. Never delete, rename or move vault files. Refuse files that are not UTF-8.
  4. Nothing resolves outside the vault, symlinks included (`NoteVault.resolve`).
  5. A discarded conflict version goes to the recovery folder first; if that fails, discard nothing.
  6. Anything that reports success to the user (capture, task add) has already reached disk.

**Luuna** (Increment 3)
- The app reads runtime-backed project and ticket data only through fixed-argv `~/.local/bin/lu … --json`, with source identity checks, distinct source states and stale-response rejection. Resolve the executable to an absolute path; never start or initialize the runtime from the app.
- Board ticket writes (approved 2026-12-05) use only the top-level runtime commands `lu create-ticket`, `edit-ticket`, `close-ticket` and `reopen-ticket`, with fixed argv, `--json` and an explicit `--revision` the app read. Never use `lu tickets <verb>`, a component command on the current folder's store. Create sends the acceptance criteria the runtime requires; an edit changes only the title and intent, never criteria. Each write runs only on an explicit user action (saving in the note popup, or confirming a close or reopen with `y` or a click), and the board is re-read from the runtime afterwards.
- The canonical developer checkout is `~/github/luuna/luuna`, distinct from the managed runtime source. Never treat a checkout as the selected runtime store. Org app writes, and Luuna app writes other than Board ticket edits, were declined.

**The Assistant**
- Vault writes (approved 2026-11-26) go only through `VaultChanges`: `create_note`, `edit_note` and `append_to_note` on visible, in-scope `.md` paths in existing folders (never the root), conflict-checked against the exact text read, never deleting, renaming or moving. Settings → AI → Agent sets the approval policy; edits to existing text, links/embeds and anything past the per-run cap always wait for review. Every event is journaled by hash (`agent/vault-journal.jsonl`), never by text. All other tools stay read-only; Org and Luuna writes stay declined. Accepted restart records remain app-owned.
- Statuses, owners, paths and dates in the UI come from adapters, never from model text. Claims must cite a record ID or path.
- Note text leaves the Mac only when the user has enabled the Assistant. Keys live in the Keychain. Never log note text, chat or keys.
- Keep the transcript append-only; replay thinking blocks unchanged. Saved conversations (approved 2026-11-26, on by default, Settings → AI → Agent) are AES-GCM sealed under a Keychain key in `agent/conversations/`; nothing else writes chat to disk.
- The opt-in Luuna engine (2026-12-05) runs the loop in Luuna's agent host over its socket while every tool still runs in the app; the local loop stays the default. See docs/AGENT-RUNTIME.md › Luuna engine.

**UI and state**
- App-owned files (settings, `tasks.json`, recovery, and later the ledger and associations) live in `~/.config/daily-workspace/` via `WorkspaceDirectory`. Never write them to Application Support or the vault. Secrets stay in the Keychain.
- Every source has distinct states: unsupported, unauthorized, unavailable, uninitialized, refused, partial/stale, empty, populated. An inaccessible source is never shown as "nothing to do".
- "Captured" or "Saved" appears only after a durable local save. Capture destinations are always explicit.

**Working alongside other agents**
- Run `git status` before starting. If another agent's changes are staged or in progress, don't edit the same files and don't commit their work.
- Commit only when asked. Never sweep someone else's staged files into your commit.

## Decisions log

The owner's dated decisions are in [docs/DECISIONS.md](docs/DECISIONS.md). They override older rules here and in other docs. Before you start, search it for the feature, file or setting you are changing (`grep -n -i '<term>' docs/DECISIONS.md`). Add one dated line at the top of it per session for any decision a future agent would otherwise re-litigate.

## Luuna Project Onboarding

Registered 2026-11-13 after explicit owner approval:

- Runtime project: `daily-workspace`; repository: `app`; checkout: `/Users/bnelly/github/misc/daily-workspace`.
- Registration initially confirmed manifest revision `1` (`sha256:995f1f50a35d1fd44c1067558ac3fdc5bd240028052b625a1132347974781db4`); the current runtime reports revision `2` (`sha256:e22f2cbaf615a833b532e310720ecd8f11c58a1b36f13593ce4ef23a98c20291`). Always read `lu project daily-workspace --json` before relying on a revision.
- Missions, Atlas and Beacon are enabled in the managed workspace `/Users/bnelly/.luuna-data/components/projects/daily-workspace`. This is distinct from the developer checkout.
- Claude reads this file through `CLAUDE.md`'s existing `@AGENTS.md`; Codex reads this file directly.

Use the verified CLI at `~/.local/bin/lu` from a safe working directory for human/agent reads: `~/.local/bin/lu health --json`, `~/.local/bin/lu project daily-workspace --json`, `~/.local/bin/lu tickets daily-workspace --json`, `~/.local/bin/lu show-ticket <id> --json`, and `~/.local/bin/lu board --project daily-workspace --json`. The app now uses fixed-argv read-only CLI JSON, but scripted coverage does not certify a live runtime. Read live help before separately requested human/agent mutations. Human/agent ticket filing outside the app uses `~/.local/bin/lu create-ticket daily-workspace ... --repository app --key <stable-key> --json`. Luuna app writes were declined under T00, except Board ticket edits (2026-12-05).

For selected expertise, `~/.local/bin/lu memory daily-workspace --query <term> --json` reads Atlas through the runtime without private-user inclusion. `~/.local/bin/lu prompts daily-workspace --json` reads Beacon prompts. Do not automatically record memory, onboard hooks, synchronize or commit. Native component onboarding previews assumed local stores; no second local store was initialized. Direct component commands must target the explicitly verified managed source, never this checkout by accident.

Required baseline recipes are `swift build`, `swift test`, `swift format lint --strict --recursive Sources Tests Package.swift`, and `swiftlint --strict`. `lu baselines daily-workspace --json` reports a passing revision-2 baseline at exact commit `d6b70d7e7d2ff97b0b823255f17f23d0301eb6a7`; this does not qualify subsequent dirty changes. Preserve dirty work.

Readable scope, migration and parity context is linked from `/Users/bnelly/github/brodynelly-brain/01-projects/daily-workspace/daily-workspace.md`. Native tickets own current scope and status. Plan confirmation does not approve implementation or publication.

<!-- luuna:start -->
## Luuna: tickets, memory and prompts
<!-- luuna-onboard:v1 -->
<!-- missions-onboard:v0.6.0 -->

Run `lu prime` at the start of every session and after compaction. It prints the context of each Luuna store in this folder: open work from Missions (`lu tickets prime --compact`), a budget-capped index of project expertise, with any session-close reminder the project configures, from Atlas (`lu memory prime`), and the prompt workflow from Beacon (`lu prompts prime --compact`). `lu tickets setup claude`, `lu memory setup claude` and `lu memory setup codex` install a session-start hook that runs it.

- **Tickets.** This project uses Missions (`lu tickets`) v0.6.0 for git-native issue tracking. `lu tickets ready` finds unblocked work, `lu tickets claim <issue>` claims it, `lu tickets new-issue --title "..."` files new work, `lu tickets breakdown prompt <issue>` decomposes large or ambiguous work, `lu tickets close <issue>` completes it and `lu tickets sync` commits `.luuna/missions/`. Never hand-edit `.luuna/missions/*.jsonl`.
- **Memory.** This project uses Atlas (`lu memory`) v0.11.0 for structured expertise. Run `lu memory prime --files <path>` before editing a file and `lu memory search "<query>"` before implementing. Record only what a future agent would get wrong without it, preferably as a `failure` record (symptom, root cause, preventive check): `lu memory record <domain> --type <convention|pattern|failure|decision|reference|guide> --description "..."`.
- **Prompts.** This project uses Beacon (`lu prompts`) for versioned prompts. Change one with `lu prompts update <name>`, then `lu prompts emit`; never edit emitted files.
<!-- luuna:end -->
