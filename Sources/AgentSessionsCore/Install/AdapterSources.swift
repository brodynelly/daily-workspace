import Foundation

/// The in-process adapters for agents that load extensions (Pi, omp) or plugins (OpenCode). Each one
/// reports state transitions only, by spawning `agentctl event` detached with one JSON line on stdin;
/// it never awaits it, never throws into the agent, and sends no prompt or message text.
/// Versioned with `agentctl`, so `agentctl install` always writes the matching adapter.
public enum AdapterSources {
    public static let marker = "agent-sessions adapter"
    public static let version = 1

    /// Shared by all three: the guarded, detached sender.
    static func sender(agentctl: String, adapter: String) -> String {
        #"""
        // \#(marker) v\#(version) — installed and managed by `agentctl install`. Do not edit:
        // `agentctl install` rewrites it and `agentctl uninstall` removes it.
        // Reports session state transitions to agentctl (Daily Workspace's agent sessions). Sends ids, cwd,
        // model and event names only; never prompts, messages or tool input.
        import { spawn } from "node:child_process"

        const AGENTCTL = \#(jsString(agentctl))
        let sequence = 0

        function send(payload: Record<string, unknown>): void {
          try {
            const child = spawn(AGENTCTL, ["event"], { stdio: ["pipe", "ignore", "ignore"], detached: true })
            child.on("error", () => undefined)
            child.stdin?.on("error", () => undefined)
            child.stdin?.end(JSON.stringify({
              v: 1, seq: ++sequence, ts_ms: Date.now(), pid: process.pid, adapter: \#(jsString(adapter)), ...payload,
            }))
            child.unref()
          } catch {
            // Reporting must never disturb the agent.
          }
        }

        function safe<T>(read: () => T): T | undefined {
          try {
            return read()
          } catch {
            return undefined
          }
        }

        """#
    }

    /// Pi and omp share the extension API; the event lists differ.
    static func extensionSource(agent: AgentKind, agentctl: String) -> String {
        let events: [(String, String)] =
            agent == .omp
            ? [
                ("session_start", "event?.reason"), ("agent_start", "undefined"), ("agent_end", "undefined"),
                ("tool_approval_requested", "undefined"), ("tool_approval_resolved", "undefined"),
                ("plan_review_requested", "undefined"), ("plan_review_resolved", "undefined"),
                ("session_shutdown", "event?.reason"),
            ]
            : [
                ("session_start", "event?.reason"), ("agent_start", "undefined"),
                ("agent_settled", "event?.aborted ? \"interrupted\" : undefined"),
                ("ui_prompt_start", "event?.kind"), ("ui_prompt_end", "undefined"),
                ("session_shutdown", "event?.reason"),
            ]
        let registrations = events.map { name, reason in
            "  report(\(jsString(name)), (event) => \(reason))"
        }.joined(separator: "\n")
        return sender(agentctl: agentctl, adapter: "\(agent.rawValue)-extension@\(version)")
            + "\n" + #"""
                export default function agentSessions(pi: any): void {
                  const report = (name: string, reason: (event: any) => unknown) => {
                    try {
                      pi.on(name, (event: any, ctx: any) => {
                        try {
                          const sessions = ctx?.sessionManager
                          const sessionID = safe(() => sessions?.getSessionId?.())
                          if (!sessionID) return
                          send({
                            agent: \#(jsString(agent.rawValue)), event: name, session_id: String(sessionID),
                            cwd: safe(() => ctx?.cwd), model: safe(() => ctx?.model?.id),
                            session_file: safe(() => sessions?.getSessionFile?.()), reason: safe(() => reason(event)),
                          })
                        } catch {
                          // Never throw into the agent.
                        }
                      })
                    } catch {
                      // An event this version doesn't know is skipped.
                    }
                  }
                \#(registrations)
                }

                """#
    }

    static func openCodeSource(agentctl: String) -> String {
        sender(agentctl: agentctl, adapter: "opencode-plugin@\(version)")
            + "\n" + #"""
                const tracked = new Set([
                  "session.created", "session.deleted", "session.execution.started", "session.execution.succeeded",
                  "session.execution.failed", "session.execution.interrupted", "permission.asked", "permission.replied",
                  "form.created", "form.replied", "form.cancelled",
                ])

                // OpenCode runs server plugins once per location (directory), normally in its shared background
                // service, so `pid` is the service's and agentctl treats it as hosting many sessions.
                async function setup(ctx: any) {
                  const abort = new AbortController()
                  void (async () => {
                    for await (const event of ctx.event.subscribe({ signal: abort.signal })) {
                      try {
                        if (!tracked.has(event?.type)) continue
                        const directory = ctx?.location?.directory
                        if (event.location?.directory && event.location.directory !== directory) continue
                        const data = event.data ?? {}
                        // form.created carries its session inside the form.
                        const sessionID = data.sessionID ?? data.form?.sessionID
                        if (!sessionID) continue
                        send({
                          agent: "opencode", event: event.type, session_id: String(sessionID), cwd: directory,
                          model: safe(() => data.model?.id ?? data.modelID), parent_session_id: data.parentID,
                          reason: typeof data.reason === "string" ? data.reason : undefined,
                        })
                      } catch {
                        // Never throw into OpenCode.
                      }
                    }
                  })().catch(() => undefined)
                  return async () => abort.abort()
                }

                export default { id: "agent-sessions", setup }

                """#
    }

    /// A JavaScript string literal.
    static func jsString(_ value: String) -> String {
        guard
            let data = try? JSONSerialization.data(
                withJSONObject: value, options: [.fragmentsAllowed, .withoutEscapingSlashes]),
            let text = String(bytes: data, encoding: .utf8)
        else { return "\"\"" }
        return text
    }
}
