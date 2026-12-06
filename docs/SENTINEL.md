# Sentinel

The Sentinel is the manager's background hole-hunt (Luuna ADR 0107 and 0108): it looks for gaps in Brody's daily systems while the app is open, the way Claude Duet watches an inbox, and runs on DeepSeek through OpenRouter. The owner chose phases 0 to 2 of the plan on 2026-12-06 ([DECISIONS.md](DECISIONS.md)).

## Shape

```
SentinelScheduler (app, every 30 min + requestSweep(reason:))
  ├─ SentinelSnapshotBuilder  adapters → SentinelSnapshot (DailyCore, plain values; Mail, Gmail and Org never included)
  ├─ SentinelDetectors.all    pure checks → [SentinelCandidate] (cited records, app-written titles)
  ├─ SentinelFindings         dedupe by identity/fingerprint, resolve what disappeared, feedback → SentinelTuning
  ├─ triage                   read-only model pass on new candidates only (daily-workspace-sentinel profile or local loop with read tools)
  └─ digest                   at question-digest times outside quiet hours: one notification + the Findings card on Today
```

## Where things are

| Piece | File |
| --- | --- |
| Shared types, settings, ledger, prompts | `Sources/DailyCore/Sentinel/` |
| Scheduler (sweeps, triage, hunt, digest, activity) | `Features/Agent/SentinelScheduler.swift` |
| Triggers (vault FSEvents, Luuna store, `EKEventStoreChanged`) | `Features/Agent/SentinelTriggers.swift` |
| Read-only session, wiring | `App/AppModel+Sentinel.swift` |
| Digest notification | `Features/Agent/SentinelNotifier.swift` |
| Today card, Settings | `Features/Today/TodaySentinelSection.swift`, `Features/Settings/AISentinelSettingsSection.swift` |
| State | `~/.config/daily-workspace/agent/sentinel.json` (findings, tuning, token count; no note text) |

## Rules

- Detectors do the searching; the model only judges. A candidate cites at least one path or record id, and every word a person sees about it comes from adapters. Model text (`SentinelTriage.why`, `nextStep`) is shown labelled as the model's. The daily hunt (`hunt.model`) is the one exception: its titles are the model's words, every evidence id must be one its tools returned in that run, at most 5 per day, and only the person closes them.
- The Sentinel never interrupts (ADR 0107). Nothing is sent outside digest moments or inside quiet hours.
- It never writes. Its tools are the 10 read tools; on the Luuna engine it uses its own token on the `daily-workspace-sentinel` profile, never the `daily-workspace` token.
- Its limits (digest times, quiet hours, daily token cap) are Settings, written only by a person. No tool can change them. When `lu autonomy` exposes `question_digest`, `quiet_hours` and `daily_spend_cap`, read those instead.
- A source that could not be read produces no findings and is never shown as "nothing to do".
- Old checkboxes are never tasks; a Luuna run that completed is never a closed ticket.

## Contract for parallel work

- `DailyCore/Sentinel/SentinelModels.swift` and `SentinelSnapshot.swift` are the shared types. Change them only together with their users.
- Detectors: one type per file in `DailyCore/Sentinel/Detectors/`, registered in `SentinelDetectors.all`, tested in `Tests/DailyCoreTests/Sentinel/`.
- Triggers live in `SentinelTriggers` (app), which watches sources and calls its `onTrigger: (SentinelSweepReason) -> Void`; `AppModel` connects it to `SentinelScheduler.requestSweep(reason:)`, which debounces (at most one sweep per 2 minutes) and skips sweeps while one runs.
- Evals: planted-hole fixtures as `SentinelSnapshot` values in `Tests/DailyCoreTests/Sentinel/`.

## Detector catalog

Ids are stable (feedback and evals key on them). Day and hour thresholds are multiplied by `SentinelTuning.factor(for:)`.

| Id | Area | Candidate when | Severity | Evidence |
| --- | --- | --- | --- | --- |
| `daily.missing` | dailyNote | today's note does not exist after 10:00 | medium | notePath (expected path) |
| `daily.empty` | dailyNote | it exists but its daily section is empty after 12:00 | low | notePath |
| `inbox.stale` | inbox | an inbox note unmodified for 7 days | low (high at 30) | notePath |
| `calendar.overlap` | calendar | two timed events overlap today or tomorrow | high | eventID × 2 |
| `calendar.unprepared` | calendar | a timed event in the next 24 hours of 30+ minutes with no linked note | low | eventID |
| `calendar.no-free-hour` | calendar | today or tomorrow has no free 60 minutes between 09:00 and 18:00 | medium | eventID of the day's events |
| `luuna.stalled` | luuna | a ticket whose status is in progress has not changed for 7 days | medium | ticketID, projectID |
| `luuna.nothing-ready` | luuna | a project has open tickets but none ready and none in progress | low | projectID |
| `luuna.unhealthy` | runtime | `lu health` is not ok | high | projectID `runtime` |
| `projects.hub-stale` | projects | a hub note unmodified for 14 days while a ticket of its project changed in the last 7 | low | notePath, projectID |
| `commitments.loose-end` | commitments | a promise phrase ("I'll send", "follow up", "get back to", "remind me", "need to") in a daily note 2+ days old whose key words appear in no later daily note | medium | notePath |
| `tasks.overdue` | tasks, reminders | a task or reminder due before today | medium | taskID or reminderID |
| `sessions.waiting` | agentSessions | an agent session waiting for attention for 2 hours | medium | sessionID |
| `review.waiting` | reviewQueue | a vault change waiting for review for 2 days | low | changeID, notePath |

A completed Luuna run is never a closed ticket, ticket status words are shown verbatim, and `commitments.loose-end` titles say "possible loose end", never "task".

## Parallel build (2026-12-06)

Each piece branches from this branch and opens its PR with base `claude/project-thread-cdq0a9`, not `main`. There is no CI and no Swift toolchain in the cloud, so Swift changes are verified by building and testing on Brody's Mac.

1. **Detectors.** The catalog above as pure types in `Sources/DailyCore/Sentinel/Detectors/` (one per file), registered in `SentinelDetectors.all`, unit tests in `Tests/DailyCoreTests/Sentinel/`. Plus `AppModel+SentinelSnapshot.swift`: `@MainActor func makeSentinelSnapshot() async -> SentinelSnapshot`, mapping the daily note resolver, a `VaultScope.standard` listing of `00-inbox`, `CalendarStore`, the Luuna work store, `OpenLoopsStore` (local tasks and Reminders only), agent sessions and `VaultChanges.pending`, and setting `sources` per area.
2. **Triggers.** `SentinelTriggers` (`@MainActor`, `Sources/DailyWorkspace/Features/Agent/`) with `start()`, `stop()` and `onTrigger`, firing `.vaultChanged` on in-scope `.md` changes, `.luunaChanged` on board or ticket changes and `.calendarChanged` on `EKEventStoreChanged`, each debounced 2 minutes, with tests. Not wired into `AppModel`.
3. **Evals.** `Tests/DailyCoreTests/Sentinel/SentinelPlantedHolesTests.swift`: snapshots with a planted hole and a clean decoy per catalog id, asserting `SentinelDetectors.candidates` finds each planted hole (detector id and evidence) and nothing for decoys or unavailable sources, printing recall and precision per detector. Fails until piece 1 lands.
4. **Core (this thread).** `SentinelScheduler`, the findings store and feedback tuning, read-only triage, the daily hunt, digest delivery, the Today card, Settings, activity states, DECISIONS.md and integration.
