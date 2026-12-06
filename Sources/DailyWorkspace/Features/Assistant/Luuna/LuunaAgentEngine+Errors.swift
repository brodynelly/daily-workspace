import DailyCore
import Foundation

// Decoding model responses and turning every failure into a plain `AgentError`. Each way the host can be out of
// reach is its own message, so an unreachable or refusing host is never shown as an empty answer. No message
// echoes anything the host sent: protocol error codes are matched, never displayed.
extension LuunaAgentEngine {
    /// A model response from content blocks as Luuna sent them; each block keeps its exact bytes.
    static func response(content: [Data], message: LuunaAgentAssistantMessage?) throws -> AgentResponse {
        let blocks = content.compactMap(AgentContentBlock.init(raw:))
        guard blocks.count == content.count else { throw LuunaAgentLinkError.malformed }
        return AgentResponse(
            id: nil, model: message?.model, stopReason: message?.stopReason,
            stopDetails: message?.stopCategory.map { AgentStopDetails(category: $0, explanation: nil) },
            content: blocks, usage: usage(message?.usage ?? [:]))
    }

    /// Token counts from a message's `usage` object.
    static func usage(_ counts: [String: Int]) -> AgentUsage {
        AgentUsage(
            inputTokens: counts["input_tokens"] ?? 0, outputTokens: counts["output_tokens"] ?? 0,
            cacheCreationInputTokens: counts["cache_creation_input_tokens"] ?? 0,
            cacheReadInputTokens: counts["cache_read_input_tokens"] ?? 0)
    }

    /// A reply that isn't the one the step expects.
    static func failure(_ reply: LuunaAgentReply) -> Error {
        if case .error(let code) = reply { return codeFailure(code) }
        return LuunaAgentLinkError.malformed
    }

    /// One of the protocol's error codes (an `error` reply or `turn_failed`). `maxToolRounds` words `tool_limit` as
    /// the local loop does.
    static func codeFailure(_ code: String, maxToolRounds: Int? = nil) -> AgentError {
        switch code {
        case "tool_limit":
            let rounds = maxToolRounds.map { "more than \($0)" } ?? "too many"
            return AgentError(
                .toolLimit,
                "The Assistant needed \(rounds) rounds of lookups and stopped. Try a narrower question.")
        case "stopped":
            // Normally the assistant message's own stop reason has already ended the run with a precise reason.
            return AgentError(
                .incomplete, "The answer stopped before it finished, so it was discarded. Try a narrower question.")
        case "unauthorized":
            return AgentError(
                .unauthorized,
                "Luuna rejected the agent token. Mint a new one with `lu agent token daily-workspace --json` and "
                    + "paste it in Settings → AI → Runtime.")
        case "busy":
            return AgentError(.busy, "Luuna is still answering an earlier question in this chat. Try again soon.")
        case "model_retry_exhausted":
            return AgentError(.overloaded, "Luuna couldn't get an answer from the model after retrying. Try again.")
        case "provider_error":
            return AgentError(.server, "The model provider failed the request through Luuna. Try again in a moment.")
        case "seal_key_mismatch", "context_changed", "not_found":
            return AgentError(.engineRefused, "Luuna can't continue this conversation. Start a new chat.")
        default:
            return refusal(code)
        }
    }

    private static func refusal(_ code: String) -> AgentError {
        switch code {
        case "protocol_unsupported":
            return AgentError(.engineRefused, "This Luuna speaks another agent protocol. Update Luuna or the app.")
        case "tool_not_allowed":
            return AgentError(
                .engineRefused,
                "Luuna's daily-workspace profile doesn't allow one of the Assistant's tools. Turn it off in "
                    + "Settings → AI → Runtime, or allow it in the profile.")
        case "profile_invalid":
            return AgentError(.engineRefused, "Luuna's daily-workspace agent profile is invalid.")
        default:
            return AgentError(
                .engineRefused,
                "Luuna's agent host refused the request. If it keeps happening, choose This Mac in Settings → AI → "
                    + "Runtime.")
        }
    }

    /// Any failure of a Luuna run, as the error the session reports. Cancellation passes through unchanged.
    static func agentError(_ error: Error) -> Error {
        switch error {
        case is CancellationError, is AgentError: return error
        case let link as LuunaAgentLinkError: return linkFailure(link)
        case let setup as LuunaAgentSetupError: return setupFailure(setup)
        case let read as LuunaReadFailure: return socketLookupFailure(read)
        case let refusal as LuunaAgentModelError:
            return AgentError(
                .engineRefused,
                "Luuna's daily-workspace profile doesn't offer the model \(refusal.model). Choose one of its models in "
                    + "Settings → AI, or add it to the profile.")
        case let credential as LuunaAgentCredentials.Failure:
            Log.assistant.error("Luuna agent credential unusable: \(String(describing: credential), privacy: .public)")
            return AgentError(
                .keychain, "The Luuna engine's seal key in the Keychain can't be used. It was left unchanged.")
        default:
            if (error as NSError).domain == NSOSStatusErrorDomain {
                // `KeychainAPIKeyStore` reports a failed read or save of the token or seal key this way.
                Log.assistant.error("Luuna agent Keychain access failed: \(Log.code(error), privacy: .public)")
                return AgentError(.keychain, "The Keychain could not be read: \(error.localizedDescription)")
            }
            Log.assistant.error("Luuna engine failed: \(Log.code(error), privacy: .public)")
            return AgentError(
                .engineRefused,
                "The Luuna engine failed unexpectedly. Try again, or choose This Mac in Settings → AI → Runtime.")
        }
    }

    private static func linkFailure(_ error: LuunaAgentLinkError) -> AgentError {
        switch error {
        case .notListening:
            return AgentError(
                .engineUnavailable,
                "Luuna's agent host isn't running (nothing at its agent socket). Start Luuna, then ask again.")
        case .refused:
            return AgentError(
                .engineUnavailable,
                "Luuna's agent socket refused this app: it accepts only apps running as the user that runs Luuna.")
        case .timedOut: return AgentError(.engineUnavailable, "Luuna's agent host didn't answer in time. Try again.")
        case .dropped: return AgentError(.network, "The connection to Luuna's agent host dropped. Try again.")
        case .malformed: return AgentError(.engineRefused, "Luuna's agent host sent a reply this app couldn't read.")
        case .messageTooLarge:
            return AgentError(
                .tooLarge,
                "This question or a tool result is larger than Luuna's 4 MiB message limit, so it wasn't sent. "
                    + "Ask a narrower question.")
        }
    }

    private static func setupFailure(_ error: LuunaAgentSetupError) -> AgentError {
        switch error {
        case .wrongProvider:
            return AgentError(
                .engineRefused,
                "The Luuna engine runs Anthropic models only. Choose Anthropic in Settings → AI, or This Mac as the "
                    + "engine.")
        case .missingToken:
            return AgentError(
                .missingKey,
                "Paste the Luuna agent token in Settings → AI → Runtime. Mint it with "
                    + "`lu agent token daily-workspace --json`.")
        case .noRuntimeConnection:
            return AgentError(
                .engineUnavailable, "Connect Luuna in Settings first: `lu agent socket` needs it.")
        case .unusableSocket:
            return AgentError(.engineUnavailable, "`lu agent socket` didn't name a usable socket path. Update Luuna.")
        }
    }

    /// `lu agent socket --json` failed: the runtime's own source state, worded for the engine.
    private static func socketLookupFailure(_ failure: LuunaReadFailure) -> AgentError {
        switch failure {
        case .unauthorized:
            return AgentError(
                .unauthorized, "Luuna rejected the runtime token while finding its socket. Check Settings.")
        case .unsupported:
            return AgentError(.engineUnavailable, "This Luuna has no agent host (`lu agent socket`). Update Luuna.")
        case .unavailable:
            return AgentError(
                .engineUnavailable, "Luuna's runtime isn't reachable, so its agent socket is unknown. Start Luuna.")
        case .refused, .undecodable:
            return AgentError(.engineUnavailable, "`lu agent socket` didn't name a usable socket path. Update Luuna.")
        }
    }
}
