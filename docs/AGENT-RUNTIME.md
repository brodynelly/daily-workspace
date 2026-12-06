# Assistant agent runtime

How the Assistant runs a question: the loop, its limits, how to configure them and how to extend it. The rules in [AGENTS.md](../AGENTS.md) (statuses from adapters, no logged content) still apply. Vault writes, memory, saved conversations and routines are described in [DURABLE-AGENT.md](DURABLE-AGENT.md).

## Shape

```
AssistantSession.send / draftRestartRecord        (profile: chat or draft; effort and schema)
  └─ runLoop                                      (AssistantSession+Loop.swift)
       ├─ sendRequest ─ RetryingAgentTransport ─ AnthropicClient | OpenRouterClient
       │                  (SDK backoff, only before anything streamed)
       ├─ checkStop     refusal · max_tokens · model_context_window_exceeded · empty
       └─ runTools ─── AssistantToolRunner         (concurrent, ordered results)
                          enabled tools only → ToolArguments check → AgentDeadline → result budget
  every step → AgentRunEvent → AgentRunTrace (summary) + observers + one public log line
```

The loop stays hand-written on purpose: Anthropic's guidance is to keep agents simple and transparent, and the app's constraints (thinking blocks replayed byte-for-byte, an append-only transcript, vault writes only through `AgentWorkspace`/`VaultChanges` and its approval policy) are easier to guarantee without a framework. The transcript is never trimmed or summarised client-side: on Opus 5.5 that would invalidate later thinking blocks. Context is bounded where it enters instead, through tool result budgets.

## Configuration

`~/.config/daily-workspace/settings.json`, key `assistantRuntime`, also editable in **Settings → AI → Runtime**. Edit the file only while the app is closed (the app rewrites it). Missing or mistyped keys keep their defaults, and every value is clamped.

| Key | Default | Range | Effect |
| --- | --- | --- | --- |
| `maxToolRounds` | 8 | 1–20 | Tool rounds per question; the last round tells the model to answer from what it has. |
| `maxOutputTokens` | 16000 | 1024–64000 | `max_tokens` per request. |
| `chatEffort` / `draftEffort` | `low` / `medium` | `low` `medium` `high` `xhigh` `max` | `output_config.effort` for chat turns and restart drafts. |
| `maxRetries` | 2 | 0–5 | Retries of 408/409/429/5xx/529, timeouts and dropped connections. |
| `toolTimeoutSeconds` | 30 | 2–300 | A slower tool call is answered with "source unknown right now, not empty". |
| `maxToolResultBytes` | 100000 | 4096–400000 | Larger results are cut on a character boundary with a narrowing hint (about Claude Code's 25,000-token cap). |
| `disabledTools` | `[]` | tool names | Removes tools from the request and refuses calls to them. Changing it starts a new conversation, and chats from before the change reopen without their model context. |
| `engine` | `local` | `local` `luuna` | Which loop answers chat turns and routines (see "Luuna engine (opt-in)"). An unknown value means `local`. Switching starts a new conversation. |

```json
"assistantRuntime" : {
  "chatEffort" : "low",
  "disabledTools" : [ "get_agenda" ],
  "maxRetries" : 2,
  "maxToolRounds" : 10
}
```

Changes apply from the next question; a running answer keeps the limits it started with. Settings can only narrow what the app built in. There is no setting that adds a tool, a write or a command hook.

## Luuna engine (opt-in)

`engine: "luuna"` (**Settings → AI → Runtime → Engine**) hands chat turns and routines to Luuna's shared agent host instead of `runLocalLoop`. The owner chose this on 2026-12-05 (option A in DECISIONS.md): one durable agent layer in Luuna that several apps use, each through its own profile. `local` stays the default and is unchanged.

```
AssistantSession.runLoop ─ engine(for:)            (AssistantRunEngine.swift)
  ├─ LocalRunEngine ─ runLocalLoop                 (default; always for restart drafts)
  └─ LuunaAgentEngine ─ LuunaAgentTurn             (Features/Assistant/Luuna)
       ├─ lu agent socket --json                   (LuunaCLIReader, LUUNA_NO_AUTO_START=1; never starts Luuna)
       ├─ UnixSocketAgentConnection                (NWConnection to .unix(path:), JSONLFramer: reads ≤ 64 MiB, sends ≤ 4 MiB)
       ├─ LuunaAgentClient                         (request ids, replies by reply_to, queued events)
       └─ tool_call → session.runTools ─ AssistantToolRunner → tool_result (park_token)
```

- **Protocol.** Luuna agent protocol v1: newline-delimited JSON on `<LUUNA_DATA_DIR>/agent/agent.sock`. Each question opens one connection: `hello` (the per-app token and the seal key), `open` (system prompt as one string, the offered tools as `{name, description, input_schema}`, model, effort, `max_output_tokens`, `max_tool_rounds`, adaptive thinking), `submit` (a fresh `request_id`, the same opening content blocks the local loop sends), then events until `turn_finished` or `turn_failed`. Wire types: `DailyCore/Luuna/LuunaAgentInbound.swift` (server → app) and `LuunaAgentOutbound.swift` (app → server). The app implements the client side of the 2026-12-05 amendments A1–A5, A10, A11 (`delete_all`) and A12 (`history` by `turn_id`) (`agent-layer/protocol-v1-amendments.md`). A host line may be up to 64 MiB (a `history` reply can be large); a message the app sends stays under the host's 4 MiB cap, and one that would not is refused before sending with its own error.
- **Tools stay in the app.** Luuna parks at every tool call. The app runs it through the same `runTools` and `AssistantToolRunner` as the local loop, so deadlines, result budgets, `disabledTools`, the `VaultChanges` approval policy and run events all apply, then answers with `tool_result` and the call's `park_token`. Luuna never touches the vault. Results are kept in memory by `call_id` before they are sent: a call Luuna offers again (only `open` re-offers, with a new park token) is answered from the stored result and never run twice. A result always carries the newest park token seen for its call.
- **Round limit.** `open` sends Settings' `maxToolRounds` as `max_tool_rounds`; Luuna clamps it to its profile's limit and runs the last round without tools. A model that still asks for tools fails the turn with `tool_limit`, shown as the local loop's "needed more than N rounds" error.
- **Transcript.** Each `assistant_message` arrives as the provider's message JSON byte-for-byte; its content blocks are cut from it unchanged (`RawJSON`) and appended to the local transcript exactly as the local loop would (`replayableContent`, `checkStop`). Its text is shown from the message; the `text_delta` Luuna sends after it is ignored, so it is never counted as another request. Luuna keeps its own durable copy, AES-GCM sealed with a 32-byte key that only this app holds (Keychain `app.dailyworkspace.luuna`, account `agent-seal-key`, generated once with `SecRandomCopyBytes`). Luuna holds the key in memory per connection and never writes it.
- **Conversations.** Which Luuna conversation holds each of the app's conversations is kept in memory only. `open` with a known id that answers `context_changed` (or `not_found`) starts a new Luuna conversation, the same rule as `contextFingerprint`. Conversation ids are never written to disk, so a saved chat reopened after a relaunch continues with fresh context. The engine is part of `contextFingerprint` only when it is `luuna`, so local fingerprints are unchanged. Clearing a chat (New chat, a new vault context, changed tools) or deleting a saved chat sends a best-effort `delete` for Luuna's copy on its own connection. Delete all history sends `delete_all` (A11) keeping only the chat still open, so Luuna also deletes copies from earlier launches whose ids the app never kept; a host without `delete_all` gets a `delete` per id this launch knows. Neither blocks the UI, and a failure is logged by code only. Reopening another saved chat keeps the one left, so switching back still resumes it.
- **Discarded turns.** A turn the app discards is excluded from what Luuna replays (A3): a failed turn, a cancelled one, and a message stopped by `refusal`, `max_tokens` or `model_context_window_exceeded`, which Luuna commits, sends, then fails with `stopped` (the app reports the stop reason from the message and never cancels it). A turn still running from an earlier run when a question opens is cancelled first, since the app kept nothing from it. When Luuna ends a turn itself (`turn_failed`, a stopped message, or a cancel from elsewhere) after a tool already changed the vault or memory, the app keeps the completed part (as after Stop) but Luuna's copy has dropped it, and the protocol has no message to keep a failed turn's part. So the app discards that Luuna conversation (forget and `delete`), and the chat's next question opens a new one whose first message starts with an `<earlier_answer_failed>` note naming each change (tool and paths) and asking the model to re-read before changing anything again. The note is sent to Luuna only, and kept until a turn carrying it is kept by Luuna (it finishes, or Luuna confirms keeping its completed part): a follow-up that fails or is cancelled before changing anything sends it again, and one that fails after a change adds its own changes to it. The earlier context does not carry over.
- **Reconnects and Stop.** A dropped stream is reconnected up to twice per question: `open` with the conversation id re-offers the calls still parked, which are answered (deduplicated, newest token), and the turn's messages are then re-read from `history` for that turn only (A12), which keeps the reply within the line cap. A re-offered call from a message the app never received is preceded by that read, so a Stop or failure keeps the round the call belongs to. The socket path is cached per runtime connection; changing the connection in Settings reads it again. A reconnect whose `open` finds the conversation idle, or a resubmit that Luuna answers as a duplicate while it is idle, means the turn ended while away; it is read from `history` at once, never waited for. Tool results are stored, counted and published as progress before Stop is checked, so a write that landed is never forgotten. On Stop (or any failure) after a tool changed something, the app keeps the turn's completed part, sends Luuna every result it hasn't had acknowledged, then `cancel {keep_partial: true}`, and Luuna keeps the same part (A4); otherwise a plain `cancel` drops the whole turn on both sides.
- **Credentials.** The per-app token is minted with `lu agent token daily-workspace --json` and pasted in Settings → AI → Runtime (Keychain `app.dailyworkspace.luuna`, account `agent-token`). The provider key is Luuna's own (its credential chain: `ANTHROPIC_API_KEY` or `OPENROUTER_API_KEY`); the app's own keys are not sent over the socket. Settings → AI → "Use this key in Luuna" copies the app's saved OpenRouter key into Luuna's chain once, on click (`LuunaCredentialSharer`: `lu auth set OPENROUTER_API_KEY`, key on stdin); Luuna reads it from its next restart. With the Luuna engine the chat (Assistant screen, inspector, Quick Panel) needs only the agent token to ask (`AssistantKey.canAsk`); restart drafts still run locally and need the app's key. The engine follows the Assistant's provider (amendment A13): with OpenRouter selected, `open` carries `provider: "openrouter"` and the OpenRouter model (default `deepseek/deepseek-v4-flash`), without `effort` or `thinking`, which are Claude-only, and Luuna leaves thinking blocks out of what it replays to OpenRouter. A Luuna whose `hello_ok` has no `providers` predates OpenRouter, so the app refuses before opening rather than let it run the model id on Anthropic. The model must be one Luuna's `daily-workspace` profile lists.
- **Profile parity.** Luuna's built-in `daily-workspace` profile lists every `AssistantTool` by name, and Luuna refuses the whole `open` (`tool_not_allowed`) when the app offers a tool the profile doesn't list. Adding or renaming a tool therefore needs the same change in Luuna (`crates/luuna-agent/src/profile.rs`): the new profile text, and the previous text moved into its superseded list so installed copies are replaced. Until both ship, every question on the Luuna engine fails. `LuunaAgentProfileParityTests` mirrors the profile's list and fails when the two drift.
- **Failures are source states.** No socket, host not running, a socket that refuses this user (the host's peer check), missing or rejected token, a model the profile doesn't offer (`hello_ok.models`), an oversized message, the round limit, `busy`, profile or tool refusals, protocol mismatch and dropped connections each get their own message (`LuunaAgentEngine+Errors.swift`). None is shown as an empty answer, and no message repeats anything the host sent.
- **Not moved.** Restart drafts always run locally (structured output on a read-only side request, which the protocol does not carry). Routines still run only while the app is open, in a sibling session on the selected engine. Logs and run events stay content-free.

## Retries

`RetryingAgentTransport` wraps any `AgentTransport` and follows the official Anthropic SDKs: 2 retries, a wait of `min(0.5 × 2ⁿ, 8)` seconds shortened by up to 25 % at random, and the server's `retry-after-ms`, `retry-after` and `x-should-retry` headers. Two app-specific rules: a request is never retried once any text or tool call has streamed (so nothing the person saw is repeated), and a server wait longer than 60 s, or a 429 with no `retry-after` (a spent cap), fails at once with the server's message.

## Observability

`AgentRunEvent` (request started/finished, retrying, tool started/finished, finished) carries names, counts, stop reasons, token usage and durations, never questions, note text, tool arguments or answers, following OpenTelemetry GenAI's no-content default. `AssistantSession.addRunObserver` registers a hook; `lastRunSummary` and `conversationUsage` are published for the UI; one `Log.assistant` line per run records the summary. Each answer card shows its tokens: billed input (with the cached share), output, and how much of the context window the conversation now fills.

## Adding a tool

1. Add a case to `AssistantTool` with its `summary` (3–4 sentences: what, when, what it returns) and `parameters`.
2. Add its read to `AssistantContext` (and `WorkspaceAssistantContext`), applying the vault exclusion policy and source states first.
3. Add its branch to `AssistantToolRunner.execute`, returning cited paths or record IDs.
4. Add golden-set cases. Deadlines, result budgets, `disabledTools`, Settings toggles and run events apply automatically.

A read tool must be read-only. A vault write goes through `AgentWorkspace` and `VaultChanges` (see DURABLE-AGENT.md), never straight to `NoteVault`; writes to any other owner need the owner's approval first.

## Deliberately not adopted

User command hooks (the approval policy in DURABLE-AGENT.md gates writes), model-based tool routing (the tool set is small enough to offer whole), client-side history pruning or summarisation (breaks replayed thinking), dollar-cost estimates (prices change; tokens are shown instead), and server-side context editing or compaction (beta; revisit if long chats hit the context window). The research behind these choices is summarised in the PR that introduced this layer.
