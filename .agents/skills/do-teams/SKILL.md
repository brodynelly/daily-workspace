---
name: do-teams
description: Run an explicitly requested implementation or review as a Luuna-backed team with durable tickets, independent file ownership, and evidence-based closeout.
argument-hint: <requirement or ticket ID>
disable-model-invocation: true
---

# Run a Luuna team

Invocation: $ARGUMENTS

Use the requirement or ticket ID supplied with the invocation. Ask for it if absent. Stay in the existing checkout and use the Git root as the working directory for `lu`. Follow repository instructions and any owner-approved runtime, store, or publication rules. A team profile cannot grant permission.

## 1. Load project context

Read `.do-teams/team-profile.md` if present. If unavailable, use `lu prompts resolve team-profile` from the policy-approved store. If both are absent, run the init-do-team workflow first. Load applicable project instructions, then run `lu prime`, search Atlas and Missions for the requirement, and prime Atlas for the files you expect to touch. Retain useful memory IDs. Use an existing ticket when it clearly matches. Check each component's actual help for unfamiliar syntax.

Confirm the checkout and authorized store before invoking any component commands. If the project uses a managed store, resolve its identity and use only repository-approved runtime commands. If the configured store is unavailable, diagnose using approved read-only commands and stop before team dispatch. Preserve the current ticket and memory records. Never hand-edit component data.

## 2. Choose the pattern

- **Implementation** uses builders with exclusive ownership and reviewers who did not implement the part they review.
- **Council** uses read-only scouts or reviewers, each with a separate question or perspective. Use one seed and no child tickets.
- Handle an indivisible task with one builder or directly. Scout unfamiliar boundaries before dividing a large task.

Use domain agents mapped by the profile when they exist and have suitable tools. Otherwise use lu-build, lu-scout, or lu-review with the same domain instructions. Claude plugin roles may be namespaced. In Codex use custom project agents if registered, or give a default agent the corresponding role contract. In Claude use native team APIs when enabled and report-based subagents otherwise. In Codex use the available collaboration tools and route coordination through the lead. Use serial execution if collaboration tools are unavailable. Report which mode actually ran.

## 3. Plan and record ownership

Capture staged, unstaged and untracked paths and preserve pre-existing edits. For relevant files that are already dirty, record the existing diff so you can detect changes to those same paths. Record the baseline before dispatch. Use or create one seed and claim it under the lead identity. For implementation, plan one child per independent part. Use `lu tickets breakdown prompt`, `breakdown submit` and `breakdown show` where supported, or the project's approved ticket API. Reread the generated dependency graph and review the plan if requested by Missions. Diagnose one-sided links with `lu tickets doctor`. Run a repair only if its effects are understood and authorized.

Record the exact owner, deliverable, file paths, dependencies and acceptance checks in each child. Use one identity for assignment and claim. Verify the resulting ticket state, including readiness and blockers, before relying on it. Give shared manifests, lockfiles, migrations and generated outputs one owner or reserve them for the lead. Do not dispatch overlapping ownership. Keep tasks blocked until their prerequisites are verified. Respect runtime approval gates and policies on ticket and store writes. When a required write is unavailable, report what is blocked before dispatch.

## 4. Assign ready work

Each assignment must be self-contained. Include the ticket ID, working directory, goal, owned paths, relevant instructions and skills, dependency outputs, Atlas anchors, validation commands, and expected response fields. Pass role-specific domain rules and only the context needed. If a generic agent takes domain work, include the approved domain prompt (for example, `lu prompts resolve domain-<name>`) when one exists. Scouts and reviewers receive no write ownership. Builders report changed paths, commands with outcomes, blockers and candidate learnings. The lead owns ticket transitions, review state and repository-wide commands.

## 5. Coordinate and recover

Track progress in Missions. Reconcile agent completion with the ticket before starting dependent work. If a builder fails, keep the child open, record the reason, and reassign only after the old writer stopped. For a collision, pause the affected work, inspect the diff and reconcile ownership without reverting anyone's changes. Ask before entering a new scope. If a reviewer requests changes, hold downstream work, reopen the child if needed, rerun its checks after repair, and request review again.

## 6. Verify

Compare each reported path with the actual changes against the baseline. Read staged and unstaged diffs and inspect newly created files. Investigate changes outside assigned ownership before accepting the work. Run the profile's required commands for affected domains and lead-only checks. Use independent review for risky changes or work spanning three or more parts. Report each check's observed outcome and any platform or credential limits. A skipped check or zero-test run does not satisfy acceptance.

## 7. Record and close

1. Run the approved Atlas learning inspection (`lu memory learn` where available).
2. Record durable, verified findings only. Include domain, root cause, prevention, explicit path anchors and seed provenance. Confirm Atlas outcomes only for records actually used.
3. Check Missions, Atlas and Beacon health and inspect in-progress tickets from this run. Diagnose repairs before changing store data.
4. Close verified children and close the seed once its acceptance criteria are met. Leave unfinished work open with the reason. Record authorized follow-ups through Missions.
5. Commit or sync only when the user and repository permit it. Luuna store sync commands can create commits. Release active teammates or collect their final reports.

## 8. Report

Give the pattern, execution mode, seed ID and completion state. Include each teammate, role, ticket and result. List changed files, checks with actual outcomes, memory IDs, health findings, follow-ups and pending commits. For a council, summarize evidence, agreement, dissent and the recommended decision.


## Commands for an approved checkout-backed store

Use these commands from the selected Git root when the project authorizes direct component access. Substitute the IDs, names and paths from the run. For a managed project, use its approved runtime commands and revision requirements instead.

- Discover prior work with `lu tickets search "<keywords>"`, `lu memory search "<keywords>"` and `lu memory prime --files <paths>`.
- Create a missing seed with `lu tickets new-issue --title "<requirement>" --type task --json` and claim it with `lu tickets claim <seed> --as lead --json`.
- For child planning, inspect `lu tickets breakdown prompt <seed> --json`, fill its plan schema, and send it to `lu tickets breakdown submit <seed> --plan -` through stdin. Read the saved result with `lu tickets breakdown show <seed>`. Label each child by domain and use the plan's dependency fields.
- Store the assignment with `lu tickets update <child> --assignee <name> --description "<task, owned paths, dependencies and checks>"`. Check `lu tickets ready` and claim with `lu tickets claim <child> --as <name>` when its writer starts.
- Use `lu tickets query --status in_progress` and `lu tickets blocked` to coordinate. Record acceptance using `lu tickets close <id> --reason "<verified result>"`.
- Inspect `lu memory stale`, `lu memory doctor`, `lu tickets doctor` and `lu prompts doctor` during closeout. Use `lu memory record --help` for anchored records and `lu memory outcome --help` for confirmations.
