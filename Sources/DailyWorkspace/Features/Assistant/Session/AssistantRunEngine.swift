import DailyCore
import Foundation

/// One question's run of the tool loop, as `send`, `makeDraft` and routines start it.
struct AssistantEngineRun {
    /// The conversation so far (the local transcript).
    var base: [AgentMessage]
    /// The new user message: context blocks and the question.
    var opening: AgentMessage
    /// The selected provider's key for the local engine; empty for the Luuna engine, which uses Luuna's own.
    var apiKey: String
    var options: AssistantSession.LoopOptions
}

/// Runs the tool loop for one question and returns what it appended, without touching `transcript`. Both engines
/// run every tool in the app through `AssistantToolRunner` (deadlines, result budgets, `VaultChanges` approval
/// policy, run events), and both return assistant content as the raw bytes the provider sent.
@MainActor
protocol AssistantRunEngine {
    func run(_ run: AssistantEngineRun, in session: AssistantSession) async throws -> AssistantSession.LoopOutcome
}

/// The app's own hand-written loop (`runLocalLoop`): the default, unchanged.
struct LocalRunEngine: AssistantRunEngine {
    func run(_ run: AssistantEngineRun, in session: AssistantSession) async throws -> AssistantSession.LoopOutcome {
        try await session.runLocalLoop(base: run.base, opening: run.opening, apiKey: run.apiKey, options: run.options)
    }
}

/// Stands in for the Luuna engine where none is wired: the run fails with a plain reason instead of falling back
/// to another engine the user did not choose.
struct UnavailableRunEngine: AssistantRunEngine {
    func run(_ run: AssistantEngineRun, in session: AssistantSession) async throws -> AssistantSession.LoopOutcome {
        throw AgentError(
            .engineUnavailable,
            "The Luuna engine isn't available in this build. Choose This Mac in Settings → AI → Runtime.")
    }
}

extension AssistantSession {
    /// Run one question on the engine Settings chose. Restart drafts always run locally: they are a structured,
    /// read-only side request over this conversation, which Luuna's protocol does not carry and must not append
    /// to Luuna's copy of the conversation.
    func runLoop(
        base: [AgentMessage], opening: AgentMessage, apiKey: String, options: LoopOptions
    ) async throws -> LoopOutcome {
        let run = AssistantEngineRun(base: base, opening: opening, apiKey: apiKey, options: options)
        return try await engine(for: options).run(run, in: self)
    }

    func engine(for options: LoopOptions) -> AssistantRunEngine {
        guard configuration.engine == .luuna, options.schema == nil, !options.readOnly else { return LocalRunEngine() }
        if let luunaEngine { return luunaEngine }
        return UnavailableRunEngine()
    }

    /// Whether a saved conversation's transcript can be continued here. Luuna keeps its own copy of a conversation,
    /// so a Luuna chat continues only while this app session still knows which Luuna conversation holds it.
    func canResume(_ conversation: UUID) -> Bool {
        configuration.engine == .local || luunaEngine?.knows(conversation) == true
    }
}
