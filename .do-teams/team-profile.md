# Daily Workspace team profile

## Instructions file

Read [AGENTS.md](../AGENTS.md) and the latest decisions in
[docs/DECISIONS.md](../docs/DECISIONS.md). Claude Code reads AGENTS.md via
CLAUDE.md. Follow any nested instructions and the docs for the assigned area.
Verify the runtime checkout with `lu project daily-workspace --json` and
`lu store-mode daily-workspace --json`. The December 5 onboarding decision
selects repository mode for repository `app`, using this checkout's existing
`.luuna/` stores. Check the registration if it names another checkout or store. For Codex
coordination, use the direct component commands from the verified Git root
when the tracked store is approved and the runtime cannot bind to that copy.
Do not create or migrate a store to work around a mismatch. Run `lu prime`
from the Git root after verification.

## Domains

Use the tracked Beacon profile, `lu prompts resolve team-profile`, for
domain-specific expertise, scope and Swift test filters. The Codex fallback
roles are `lu-scout`, `lu-build` and `lu-review`.

| Domain | Source ownership |
| --- | --- |
| Vault | DailyCore/Vault and Features/{Notes,Capture,Search}, Shared/Vault |
| Assistant | DailyCore/Agent and Features/{Assistant,Agent} |
| Quick Panel | DailyCore/QuickPanel and Features/QuickPanel |
| Luuna | DailyCore/{Luuna,Projects,Graph} and Features/{Luuna,Projects} |
| App and UI | DailyWorkspace/App, other DailyWorkspace features and shared code, other DailyCore folders |
| Agent sessions | AgentSessionsCore, AgentControl and their test targets |
| Tooling | DailyControl, scripts and packaging |

Paths are under `Sources/`, with `Features/` and `Shared/` under
`DailyWorkspace/`. Assign matching test files by exact path. Changes spanning domains, including shared test helpers, need a single named owner.

## Shared files

The lead owns package configuration, Info.plist, root instructions,
the decisions log, and the agent and Luuna setup. Give app wiring, settings
schemas and shared test fakes one writer per run. The lead coordinates any
edits across domain boundaries.

## Lead-only commands

From the Git root, reconcile and transition Missions tickets, run combined
checks, and run snapshot checks for main-window UI work. Only the lead runs
checkout-wide formatting, prompt emission, package or installer scripts, or
any explicitly authorized commit or sync. Preserve existing store data and
hooks during setup.

## Checks

Use the per-domain filters in Beacon and run `just check` for integration.
The app build, Swift test suite, Swift format, and SwiftLint are required.
There is no CI: run them on the owner's Mac (macOS 15). On Linux, report those native checks as unavailable and
run portable checks where applicable, including `bash -n` on scripts and
`git diff --check`. Report which tests actually ran. Fake-backed tests do
not verify live system integrations.

## Commit policy

Only the lead commits or publishes, within the user's explicit authorization.
Stage paths from this run and preserve pre-existing changes. Luuna sync can
commit store files, so use it only when the scope includes those commits.

## Teammate rules

Builders own disjoint paths. Scouts and independent reviewers work
read-only. Keep checkout-wide operations with the lead. Use fixture data
and fakes for app checks. Report changed paths, commands and results,
unverified behavior, and any durable learning or blockers.

## Examples

- Implementation: assign a Luuna board filter to the Luuna builder and the
  launcher controls to the Quick Panel builder. Have the second ticket wait
  for the filter API. Ask a reviewer to check both against the native status
  rules.
- Council: ask the app, Vault and Assistant scouts to trace the same refresh
  operation through their areas. They return file and line evidence to the
  lead without editing the checkout.
