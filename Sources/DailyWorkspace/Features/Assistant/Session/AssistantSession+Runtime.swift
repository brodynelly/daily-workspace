import DailyCore
import Foundation

extension AssistantSession {
    struct Configuration: Sendable {
        var provider: AssistantProvider = .anthropic
        /// `local` runs `runLocalLoop`; `luuna` hands chat turns to Luuna's agent host (`LuunaAgentEngine`).
        var engine = AssistantEngine.local
        var model = "claude-opus-5-5"
        var maxTokens = 16_000
        var maxToolRounds = 8
        /// `pause_turn` continuations allowed per request chain.
        var maxContinuations = 4
        var chatEffort = AgentEffort.low
        var draftEffort = AgentEffort.medium
        /// Automatic retries of transient model failures (rate limit, overload, server, dropped connection).
        var retry = AgentRetryPolicy()
        /// Seconds one tool call may take; nil for no deadline.
        var toolTimeout: TimeInterval? = AssistantRuntimeSettings.defaultToolTimeoutSeconds
        /// Largest tool result sent to the model, in UTF-8 bytes; nil for no cap.
        var maxToolResultBytes: Int? = AssistantRuntimeSettings.defaultMaxToolResultBytes
        /// Tools offered to the model; others are refused.
        var enabledTools: Set<AssistantTool> = Set(AssistantTool.readOnly)
        /// What the Assistant may change; shapes the system prompt.
        var capabilities = AgentCapabilities.readOnly
        /// The memory folder's file list for the start of each message, or nil without memory.
        var memoryIndex: @Sendable () -> String? = { nil }
        var now: @Sendable () -> Date = { Date() }
        var timeZone: @Sendable () -> TimeZone = { TimeZone.current }
        /// How retries wait (tests replace it).
        var sleep: @Sendable (TimeInterval) async throws -> Void = { try await RetryingAgentTransport.taskSleep($0) }

        /// Apply runtime limits and the engine from Settings → AI / settings.json. Provider, model and clocks are
        /// unchanged.
        mutating func apply(_ limits: AgentRuntimeLimits) {
            maxToolRounds = limits.maxToolRounds
            maxTokens = limits.maxOutputTokens
            chatEffort = limits.chatEffort
            draftEffort = limits.draftEffort
            retry = limits.retry
            toolTimeout = limits.toolTimeout
            maxToolResultBytes = limits.maxToolResultBytes
            enabledTools = limits.enabledTools
            capabilities = limits.capabilities
            engine = limits.engine
        }
    }

    /// Close a run's trace: publish and log its summary, count its tokens, and tell observers.
    func finishRun(_ trace: AgentRunTrace, error: Error?, generation: Int) {
        var summary = trace.summary
        if let agentError = error as? AgentError {
            summary.outcome = .failed(agentError.kind)
        } else if error is CancellationError || (error != nil && Task.isCancelled) {
            summary.outcome = .cancelled
        } else if error != nil {
            summary.outcome = .unknownFailure
        }
        // Counts and timings only, so the whole line can be public.
        let usage = summary.usage
        let line =
            "Assistant \(summary.profile) run \(summary.outcomeName): \(summary.requests) requests, "
            + "\(summary.toolCalls) tools, \(summary.toolErrors) tool errors, \(summary.toolTimeouts) timeouts, "
            + "\(summary.retries) retries, \(usage.totalInputTokens) in, \(usage.cacheReadInputTokens) cached, "
            + "\(usage.outputTokens) out, \(Int(summary.duration * 1000)) ms"
        Log.assistant.info("\(line, privacy: .public)")
        guard self.generation == generation else { return }
        recordRunSummary(summary)
    }

    /// The current conversation, kept in memory so the Quick Panel can list it with earlier chats.
    /// Nil while a turn is running or when nothing has been asked. A chat reopened in another context comes back
    /// exactly as it was saved (its own id, context and transcript) until a follow-up continues it as a new one.
    func archivedConversation(now: Date = Date()) -> AssistantConversation? {
        guard !isStreaming else { return nil }
        if let reopenedInOtherContext { return reopenedInOtherContext }
        guard !turns.isEmpty else { return nil }
        return snapshot(now: now, running: nil)
    }

    /// The conversation as it stands, with `running` marking a question still being answered.
    func snapshot(now: Date = Date(), running: String?) -> AssistantConversation {
        var conversation = AssistantConversation(
            id: conversationID, turns: turns, transcript: transcript, provider: configuration.provider,
            model: configuration.model, contextFingerprint: contextFingerprint,
            startedAt: conversationStartedAt ?? now, archivedAt: now)
        conversation.origin = origin
        conversation.interruptedQuestion = running
        return conversation
    }

    /// Hand the conversation to `onSave`. With no turns and nothing running it has nothing to keep, so the
    /// archive drops any file a failed first question left.
    func save(running: String?) {
        onSave?(snapshot(now: configuration.now(), running: running), running)
    }

    func userMessage(_ question: String, pageFocus: AssistantPageFocus? = nil) -> AgentMessage {
        var content = [AssistantPrompt.contextBlock(now: configuration.now(), timeZone: configuration.timeZone())]
        if configuration.capabilities.memory, let index = configuration.memoryIndex() {
            content.append(AgentContentBlock.text("<memory_index>\n\(index)\n</memory_index>").raw)
        }
        if let pageFocus { content.append(AgentContentBlock.text(pageFocus.contextText).raw) }
        content.append(AgentContentBlock.text(question).raw)
        return AgentMessage(role: .user, content: content)
    }

    /// `model` when a server-side fallback served the turn instead of the configured model.
    func fallbackModel(_ model: String?) -> String? {
        guard let model, !model.isEmpty, model != configuration.model else { return nil }
        return model
    }

    /// The restart-draft run: a separate structured request over this conversation. Nothing is written to it.
    func makeDraft(slug: String, apiKey: String, generation: Int) async throws -> RestartDraft {
        let createdAt = configuration.now()
        let opening = AgentMessage(
            role: .user,
            content: [
                AssistantPrompt.contextBlock(now: createdAt, timeZone: configuration.timeZone()),
                AgentContentBlock.text(AssistantPrompt.restartRequest(project: slug)).raw,
            ])
        let trace = AgentRunTrace(profile: "draft")
        let outcome: LoopOutcome
        do {
            outcome = try await runLoop(
                base: transcript, opening: opening, apiKey: apiKey,
                options: LoopOptions(
                    effort: configuration.draftEffort, schema: AssistantPrompt.restartSchema, generation: generation,
                    showsProgress: false, trace: trace, readOnly: true))
            finishRun(trace, error: nil, generation: generation)
        } catch {
            finishRun(trace, error: error, generation: generation)
            throw error
        }
        let observed = (turns.flatMap(\.toolCalls) + outcome.toolCalls).flatMap(\.citations)
            .filter { $0.kind == .path }.map(\.value)
        guard
            let draft = RestartDraft(
                json: outcome.finalText, projectSlug: slug, createdAt: createdAt, observedPaths: Set(observed))
        else {
            throw AgentError(.invalidDraft, "The Assistant's draft couldn't be read. Try again.")
        }
        return draft
    }
}
