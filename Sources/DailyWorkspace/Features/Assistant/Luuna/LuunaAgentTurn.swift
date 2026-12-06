import DailyCore
import Foundation

/// One question on the Luuna engine: connect, open (forking on `context_changed`), submit, then follow events until
/// the turn ends, running each parked tool call in the app. A dropped stream is reconnected (`open` with the
/// conversation id re-offers the calls still parked, each with a new park token); after one, the turn's assistant
/// messages are re-read from `history` so nothing sent while away is missing from the transcript.
@MainActor
final class LuunaAgentTurn {
    let engine: LuunaAgentEngine
    let session: AssistantSession
    let run: AssistantEngineRun
    let configuration: AssistantSession.Configuration
    let runner: AssistantToolRunner
    /// The app's conversation this turn belongs to.
    let key: UUID
    private let requestID: String
    let offered: Set<String>
    var client: LuunaAgentClient?
    var token = ""
    private var sealKey = Data()
    private(set) var conversationID = ""
    /// Luuna may have committed the submission even before it sends its accepted reply.
    private var mayHaveSubmitted = false
    var turnID: String?
    var outcome: AssistantSession.LoopOutcome
    var reconnects = 0
    /// Set by a reconnect: events may have been missed, so the end of the turn is read back from `history`.
    private var needsResync = false
    /// Whether the conversation had a turn running or parked at the last `open`.
    private var activeAtOpen = false
    /// A reconnect found the turn already over.
    var settledWhileAway = false
    var finished = false
    private var requestNumber = 0
    private var requestStart: ContinuousClock.Instant?
    /// The newest offer of each call seen on this turn, by `call_id`: a result always carries the newest park token.
    var latest: [String: LuunaAgentToolCall] = [:]
    /// Calls whose result Luuna acknowledged (`tool_result_ok`).
    var acknowledged: Set<String> = []
    /// The tool uses of the model message whose results are still being gathered.
    var openRound: [AgentToolUse]?
    /// Provider ids of the assistant messages received as events, so `resync` counts only the others.
    var receivedMessageIDs: Set<String> = []
    /// Every tool use in the transcript so far, so a call re-offered from a message never received is noticed.
    var seenToolUseIDs: Set<String> = []

    /// Stop reasons after which Luuna commits the message and then fails the turn with `stopped` (amendment A3).
    static let stoppingReasons: Set<String> = ["refusal", "max_tokens", "model_context_window_exceeded"]
    /// Luuna's own text for a call closed by `cancel {keep_partial}` (amendment A4); the kept partial says the same.
    static let cancelledText = "Cancelled by the user before this tool ran."

    init(engine: LuunaAgentEngine, session: AssistantSession, run: AssistantEngineRun) {
        self.engine = engine
        self.session = session
        self.run = run
        // One snapshot per run, as in the local loop: a Settings change applies from the next question.
        configuration = session.configuration
        runner = session.makeRunner(configuration, run: run.options.run)
        key = run.options.run.conversationID ?? UUID()
        requestID = engine.makeRequestID()
        offered = Set(configuration.enabledTools.map(\.rawValue))
        outcome = AssistantSession.LoopOutcome(appended: [run.opening])
    }

    var trace: AgentRunTrace? { run.options.trace }
    var generation: Int? { run.options.showsProgress ? run.options.generation : nil }

    func perform() async throws -> AssistantSession.LoopOutcome {
        guard configuration.provider == .anthropic else { throw LuunaAgentSetupError.wrongProvider }
        guard let token = try engine.credentials.token() else { throw LuunaAgentSetupError.missingToken }
        self.token = token
        sealKey = try engine.credentials.sealKey()
        let opened = try await connect(allowFork: true)
        if opened.active {
            // A turn of this chat outlived its run here (the app quit, or the cancel never arrived), and the app
            // kept nothing from it. A plain cancel makes Luuna drop it from what it replays too (amendment A3).
            guard let client else { throw LuunaAgentLinkError.dropped }
            let reply = try await client.request(.cancel(conversationID: conversationID))
            guard case .cancelled = reply else { throw LuunaAgentEngine.failure(reply) }
        }
        try Task.checkCancellation()
        try await resilient { try await self.submit() }
        return try await follow()
    }

    /// Close after a finished turn.
    func close() {
        client?.close()
        client = nil
    }

    /// After a failure or Stop: tell Luuna to cancel a turn still running, then close. Never awaited, so a stopped
    /// answer returns at once. When a tool already changed something, the app keeps the turn's completed part
    /// (`LoopProgress`), so Luuna gets every result the app has but hasn't had acknowledged, then
    /// `cancel {keep_partial: true}`, and keeps the same part (amendment A4). Otherwise a plain cancel drops the
    /// whole turn on both sides.
    @discardableResult
    func abandon() -> Task<Void, Never>? {
        let keepPartial = outcome.changedSomething
        let unsettled = !finished && mayHaveSubmitted && !conversationID.isEmpty
        // Until Luuna confirms it kept the completed part, the change counts as possibly lost on its side.
        if unsettled, keepPartial { engine.expectPartialCancel(self) }
        guard let client else { return nil }
        self.client = nil
        guard unsettled else {
            client.close()
            return nil
        }
        let conversation = conversationID
        let key = self.key
        let submittedTurn = turnID
        let results: [LuunaAgentOutbound]
        if keepPartial {
            results = latest.keys.sorted().compactMap { id in
                guard !acknowledged.contains(id), let call = latest[id],
                    let result = engine.answer(for: id, in: conversation)
                else { return nil }
                return toolResultMessage(result, for: call)
            }
        } else {
            results = []
        }
        let engine = self.engine
        return engine.scheduleAbandon(for: key) {
            defer { client.close() }
            let reply = try? await AgentDeadline.run(seconds: 5) {
                for message in results { _ = try? await client.send(message) }
                try Task.checkCancellation()
                return try await client.request(.cancel(conversationID: conversation, keepPartial: keepPartial))
            }
            if case .cancelled("idle", let stoppedTurn, let stoppedState)? = reply,
                let stoppedTurn, !stoppedTurn.isEmpty, submittedTurn == nil || submittedTurn == stoppedTurn,
                stoppedState == (keepPartial ? "cancelled_partial" : "cancelled")
            {
                if keepPartial { engine.confirmPartialCancel(key, in: conversation) }
            } else if !keepPartial, engine.luunaConversation(for: key) == conversation {
                // A cancelled reply with no affected turn can mean the host finished it but the app dropped it.
                // Rotate the conversation to avoid hidden replay or a late cancel targeting a follow-up.
                engine.discard(key, preservingNotice: true)
            }
        }
    }

    // MARK: Connecting

    private struct Opened {
        var active: Bool
        var pending: [LuunaAgentToolCall]
    }

    private func connect(allowFork: Bool) async throws -> Opened {
        let path = try await engine.socket()
        let connection: any LuunaAgentConnection
        do {
            connection = try await engine.connector.connect(to: path)
        } catch LuunaAgentLinkError.notListening {
            engine.forgetSocket()  // read the path again next time: Luuna may have moved its data folder
            throw LuunaAgentLinkError.notListening
        }
        let client = LuunaAgentClient(connection: connection)
        self.client = client
        let hello = try await client.request(
            .hello(token: token, sealKey: sealKey, clientVersion: engine.clientVersion))
        guard case .helloOK(_, _, let models) = hello else { throw LuunaAgentEngine.failure(hello) }
        guard models.isEmpty || models.contains(configuration.model) else {
            throw LuunaAgentModelError(model: configuration.model)
        }
        return try await open(client, allowFork: allowFork)
    }

    private func open(_ client: LuunaAgentClient, allowFork: Bool) async throws -> Opened {
        let known = engine.luunaConversation(for: key)
        var reply = try await client.request(.open(openMessage(known)))
        if known != nil, allowFork, case .error(let code) = reply, code == "context_changed" || code == "not_found" {
            // The same rule as `contextFingerprint`: a changed context continues as a new conversation.
            engine.forget(key)
            reply = try await client.request(.open(openMessage(nil)))
        }
        guard case .opened(let id, let state, let pending) = reply else { throw LuunaAgentEngine.failure(reply) }
        engine.remember(key, as: id)
        conversationID = id
        activeAtOpen = !pending.isEmpty || ["running", "parked"].contains(state)
        return Opened(active: activeAtOpen, pending: pending)
    }

    private func openMessage(_ conversation: String?) -> LuunaAgentOpen {
        LuunaAgentOpen(
            conversationID: conversation, system: LuunaAgentOpen.systemText(session.system),
            tools: AssistantTool.enabledDefinitions(configuration.enabledTools).map(LuunaAgentOpen.wireTool),
            model: configuration.model, maxOutputTokens: configuration.maxTokens, effort: run.options.effort,
            maxToolRounds: configuration.maxToolRounds)
    }

    /// Run `step`; if the stream drops, reconnect (at most `maxReconnects` times per run) and run it again.
    func resilient<T>(_ step: () async throws -> T) async throws -> T {
        while true {
            do {
                return try await step()
            } catch LuunaAgentLinkError.dropped where reconnects < engine.maxReconnects {
                try await reconnect()
            }
        }
    }

    /// Open again on a new connection. The calls still parked are re-offered with new park tokens; they are queued
    /// as events, so each is answered (from the stored result when it already ran) with its newest token.
    func reconnect() async throws {
        reconnects += 1
        client?.close()
        client = nil
        let opened = try await connect(allowFork: false)
        needsResync = true
        for call in opened.pending { latest[call.callID] = call }
        client?.enqueueFirst(opened.pending.map { .toolCall($0) })
        if turnID != nil, !opened.active { settledWhileAway = true }
        // A re-offered call from a message this connection never received: read that message first, so a Stop or
        // failure keeps the round it belongs to.
        if turnID != nil, opened.pending.contains(where: { !seenToolUseIDs.contains($0.callID) }) {
            await recoverRounds()
        }
    }

    private func submit() async throws {
        guard let client else { throw LuunaAgentLinkError.dropped }
        try Task.checkCancellation()
        // The same request id on a resubmit after a reconnect: Luuna answers `duplicate` with the same turn.
        // A note about changes a failed earlier answer made goes first, sent to Luuna only (`carriedNotice`). It is
        // kept until a turn carrying it is kept by Luuna: a turn that fails or is cancelled is dropped from replay.
        let note = engine.carriedNotice(for: key).map { [AgentContentBlock.text($0).raw] } ?? []
        let alreadyUncertain = mayHaveSubmitted
        mayHaveSubmitted = true
        let reply: LuunaAgentReply
        do {
            reply = try await client.request(
                .submit(conversationID: conversationID, requestID: requestID, content: note + run.opening.content))
        } catch LuunaAgentLinkError.messageTooLarge {
            mayHaveSubmitted = alreadyUncertain
            throw LuunaAgentLinkError.messageTooLarge
        }
        guard case .accepted(let turnID, let duplicate) = reply else {
            mayHaveSubmitted = alreadyUncertain
            throw LuunaAgentEngine.failure(reply)
        }
        self.turnID = turnID
        // A duplicate while the conversation was idle at the reconnect's `open`: the turn ended while away and no
        // event for it will come, so it is read back from `history` instead of waited for.
        if duplicate, needsResync, !activeAtOpen { settledWhileAway = true }
    }

    // MARK: Following the turn

    func follow() async throws -> AssistantSession.LoopOutcome {
        while true {
            try Task.checkCancellation()
            if settledWhileAway { return try await resync() }
            // nil: a reconnect found the turn over, so no event will come; the check above reads it from `history`.
            guard let event = try await resilient({ try await self.nextEvent() }) else { continue }
            if let outcome = try await handle(event) { return outcome }
        }
    }

    /// The next event, or nil once a reconnect found the turn already over (`settledWhileAway`): Luuna sends nothing
    /// more for it, so waiting would never end. Checked on every attempt, so a retry after a reconnect returns too.
    func nextEvent() async throws -> LuunaAgentEvent? {
        if settledWhileAway { return nil }
        guard let client else { throw LuunaAgentLinkError.dropped }
        return try await client.nextEvent()
    }

    /// Events of another conversation or turn are ignored; tool calls are answered for the whole conversation
    /// (deduplicated), since a parked call must never be left waiting. `text_delta` is ignored: Luuna sends it after
    /// the committed `assistant_message`, whose text is shown from there.
    private func handle(_ event: LuunaAgentEvent) async throws -> AssistantSession.LoopOutcome? {
        switch event {
        case .toolCall(let call) where call.conversationID == conversationID:
            latest[call.callID] = call
            try await answer([call], round: nil)
        case .turnStarted(let conversation, let turn, _) where isOurs(conversation, turn):
            beginRequest()
        case .assistantMessage(let message) where isOurs(message.conversationID, message.turnID):
            try await receive(message)
        case .turnFinished(let conversation, let turn, _, _, _) where isOurs(conversation, turn):
            if needsResync { return try await resync() }
            return try complete()
        case .turnFailed(let conversation, let turn, let code) where isOurs(conversation, turn):
            finished = true
            throw failure(code)
        default:
            break
        }
        return nil
    }

    func isOurs(_ conversation: String, _ turn: String) -> Bool {
        conversation == conversationID && turn == turnID
    }

    func failure(_ code: String) -> AgentError {
        LuunaAgentEngine.codeFailure(code, maxToolRounds: configuration.maxToolRounds)
    }

    private func receive(_ message: LuunaAgentAssistantMessage) async throws {
        beginRequest()
        let response = try LuunaAgentEngine.response(content: message.content, message: message)
        if let id = parseJSONObject(message.message)?["id"] as? String { receivedMessageIDs.insert(id) }
        finishRequest(response)
        outcome.usage += response.usage
        outcome.contextTokens = response.usage.totalInputTokens
        // Luuna fails such a turn itself (`stopped`) right after this message, so there is nothing to cancel; the
        // `turn_failed` that follows is never read, since this connection closes with the run.
        if let reason = response.stopReason, Self.stoppingReasons.contains(reason) { finished = true }
        try AssistantSession.checkStop(response, provider: .anthropic)
        closeOpenRound()
        append(response)
        if let generation, !response.text.isEmpty {
            session.receive(.text(response.text), generation: generation)
            session.receive(.text("\n\n"), generation: generation)
        }
        if response.stopReason == "tool_use", !response.toolUses.isEmpty {
            try await answerRound(response.toolUses)
        }
    }

    func append(_ response: AgentResponse) {
        outcome.appended.append(AgentMessage(role: .assistant, content: response.replayableContent.map(\.raw)))
        seenToolUseIDs.formUnion(response.toolUses.map(\.id))
        outcome.texts.append(response.text)
        outcome.finalText = response.text
        outcome.model = response.model
    }

    func beginRequest() {
        guard requestStart == nil else { return }
        requestNumber = (trace?.summary.requests ?? 0) + 1
        session.record(.requestStarted(request: requestNumber), trace: trace)
        requestStart = ContinuousClock.now
    }

    func finishRequest(_ response: AgentResponse) {
        let duration = requestStart.map { (ContinuousClock.now - $0).timeInterval } ?? 0
        session.record(
            .requestFinished(
                request: requestNumber, stopReason: response.stopReason, model: response.model,
                usage: response.usage, duration: duration),
            trace: trace)
        requestStart = nil
    }

    /// The turn ended normally. An answer with no assistant message is never shown as an empty answer.
    func complete() throws -> AssistantSession.LoopOutcome {
        finished = true
        guard outcome.appended.contains(where: { $0.role == .assistant }) else {
            throw AgentError(.incomplete, "The Assistant returned an empty answer. Try again.")
        }
        return outcome
    }
}
