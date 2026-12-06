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

## Rules

- Detectors do the searching; the model only judges. A candidate cites at least one path or record id, and every word a person sees about it comes from adapters. Model text (`SentinelTriage.why`, `nextStep`) is shown labelled as the model's.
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
