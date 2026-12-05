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
       ├─ UnixSocketAgentConnection                (NWConnection to .unix(path:), JSONLFramer, 4 MiB lines)
       ├─ LuunaAgentClient                         (request ids, replies by reply_to, queued events)
       └─ tool_call → session.runTools ─ AssistantToolRunner → tool_result (park_token)
```

- **Protocol.** Luuna agent protocol v1: newline-delimited JSON on `<LUUNA_DATA_DIR>/agent/agent.sock`. Each question opens one connection: `hello` (the per-app token and the seal key), `open` (system prompt as one string, the offered tools as `{name, description, input_schema}`, model, effort, `max_output_tokens`, adaptive thinking), `submit` (a fresh `request_id`, the same opening content blocks the local loop sends), then events until `turn_finished` or `turn_failed`. Wire types: `DailyCore/Luuna/LuunaAgentInbound.swift` (server → app) and `LuunaAgentOutbound.swift` (app → server).
- **Tools stay in the app.** Luuna parks at every tool call. The app runs it through the same `runTools` and `AssistantToolRunner` as the local loop, so deadlines, result budgets, `disabledTools`, the `VaultChanges` approval policy and run events all apply, then answers with `tool_result` and the call's `park_token`. Luuna never touches the vault. Results are kept in memory by `call_id` before they are sent: a call Luuna sends again (after a reconnect or its own restart) is answered from the stored result and never run twice.
- **Transcript.** Each `assistant_message` arrives as the provider's message JSON byte-for-byte; its content blocks are cut from it unchanged (`RawJSON`) and appended to the local transcript exactly as the local loop would (`replayableContent`, `checkStop`). Luuna keeps its own durable copy, AES-GCM sealed with a 32-byte key that only this app holds (Keychain `app.dailyworkspace.luuna`, account `agent-seal-key`, generated once with `SecRandomCopyBytes`). Luuna holds the key in memory per connection and never writes it.
- **Conversations.** Which Luuna conversation holds each of the app's conversations is kept in memory only. `open` with a known id that answers `context_changed` (or `not_found`) starts a new Luuna conversation, the same rule as `contextFingerprint`. A saved chat reopened after a relaunch continues with fresh context. The engine is part of `contextFingerprint` only when it is `luuna`, so local fingerprints are unchanged.
- **Reconnects and Stop.** A dropped stream is reconnected up to twice per question: `open` with the conversation id returns the calls still parked, which are answered (deduplicated), and the turn's messages are then re-read from `history`. Stop cancels the task and sends `cancel` for the conversation.
- **Credentials.** The per-app token is minted with `lu agent token daily-workspace --json` and pasted in Settings → AI → Runtime (Keychain `app.dailyworkspace.luuna`, account `agent-token`). The provider key is Luuna's own (its credential chain); the app's Anthropic key is not used or sent. The engine runs Anthropic models only.
- **Failures are source states.** No socket, host not running, refused socket, missing or rejected token, `busy`, profile or tool refusals, protocol mismatch and dropped connections each get their own message (`LuunaAgentEngine+Errors.swift`). None is shown as an empty answer, and no message repeats anything the host sent.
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
