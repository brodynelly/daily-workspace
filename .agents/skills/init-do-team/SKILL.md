---
name: init-do-team
description: Set up or update the Do Teams profile for an existing repository and check its Luuna store and agent setup.
disable-model-invocation: true
---

# Set up an existing repository

Use the existing Git checkout. Check for user changes and preserve its instructions, hooks, agent definitions and existing store. Read AGENTS.md, CLAUDE.md where applicable, manifests, CI and documented checks. Identify the project's authorized Luuna mode. Use the repository's existing store when it is approved. For a new project, use the supported Luuna initialization commands with the project owner's authorization. Initialization can change tracked files and Git attributes. Never replace an existing store or configure hooks as a side effect.

Create or update `.do-teams/team-profile.md` from verified repository facts. Include these sections:

1. **Instructions file** with root and nested instruction paths and store policy.
2. **Domains** with nonoverlapping path scopes, optional build/scout/review agent names and domain rules.
3. **Shared files** with explicit lead ownership or assignment rules.
4. **Lead-only commands** with checkout-wide generation, checks, and approved ticket operations.
5. **Checks** with working directories, domains, acceptance criteria and platform requirements.
6. **Commit policy** covering commits, Luuna sync and external publication.
7. **Teammate rules** with no overlap, project guardrails and the report contract.
8. **Examples** showing realistic dispatch and a read-only council.

Verify agent names against the current harness. Prefer existing domain role definitions when they fit the contracts. Register the fallback agents through the suite installer for Codex or load the native Claude plugin. Test Luuna reads from the approved store and validate a meaningful project check. Report setup, unresolved prerequisites and any branch or store changes. A profile with an unavailable store is useful documentation and remains blocked for team runs.
