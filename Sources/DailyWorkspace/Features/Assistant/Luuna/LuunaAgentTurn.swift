import DailyCore
import Foundation

/// One question on the Luuna engine: connect, open (forking on `context_changed`), submit, then follow events until
/// the turn ends, running each parked tool call in the app. A dropped stream is reconnected (`open` with the
/// conversation id re-offers the calls still parked, each with a new park token); after one, the turn's assistant
/// messages are re-read from `history` so nothing sent while away is missing from the transcript.
@MainActor
final class LuunaAgentTurn {
    private let engine: LuunaAgentEngine
    private let session: AssistantSession
    private let run: AssistantEngineRun
    private let configuration: AssistantSession.Configuration
    private let runner: AssistantToolRunner
    /// The app's conversation this turn belongs to.
    private let key: UUID
    private let requestID: String
    private let offered: Set<String>
    private var client: LuunaAgentClient?
    private var token = ""
    private var sealKey = Data()
    private(set) var conversationID = ""
    private var turnID: String?
    private var outcome: AssistantSession.LoopOutcome
    private var reconnects = 0
    /// Set by a reconnect: events may have been missed, so the end of the turn is read back from `history`.
    private var needsResync = false
    /// Whether the conversation had a turn running or parked at the last `open`.
    private var activeAtOpen = false
    /// A reconnect found the turn already over.
    private var settledWhileAway = false
    private var finished = false
    private var requestNumber = 0
    private var requestStart: ContinuousClock.Instant?
    /// The newest offer of each call seen on this turn, by `call_id`: a result always carries the newest park token.
    private var latest: [String: LuunaAgentToolCall] = [:]
    /// Calls whose result Luuna acknowledged (`tool_result_ok`).
    private var acknowledged: Set<String> = []
    /// The tool uses of the model message whose results are still being gathered.
    private var openRound: [AgentToolUse]?

    /// Stop reasons after which Luuna commits the message and then fails the turn with `stopped` (amendment A3).
    private static let stoppingReasons: Set<String> = ["refusal", "max_tokens", "model_context_window_exceeded"]
    /// Luuna's own text for a call closed by `cancel {keep_partial}` (amendment A4); the kept partial says the same.
    private static let cancelledText = "Cancelled by the user before this tool ran."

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

    private var trace: AgentRunTrace? { run.options.trace }
    private var generation: Int? { run.options.showsProgress ? run.options.generation : nil }

    func perform() async throws -> AssistantSession.LoopOutcome {
        guard configuration.provider == .anthropic else { throw LuunaAgentSetupError.wrongProvider }
        guard let token = try engine.credentials.token() else { throw LuunaAgentSetupError.missingToken }
        self.token = token
        sealKey = try engine.credentials.sealKey()
        let opened = try await connect(allowFork: true)
        if opened.active {
            // A turn of this chat outlived its run here (the app quit, or the cancel never arrived), and the app
            // kept nothing from it. A plain cancel makes Luuna drop it from what it replays too (amendment A3).
            _ = try await client?.request(.cancel(conversationID: conversationID))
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
        guard let client else { return nil }
        self.client = nil
        guard !finished, turnID != nil, !conversationID.isEmpty else {
            client.close()
            return nil
        }
        let conversation = conversationID
        let keepPartial = outcome.changedSomething
        var results: [LuunaAgentOutbound] = []
        if keepPartial {
            for id in latest.keys.sorted() where !acknowledged.contains(id) {
                guard let call = latest[id], let result = engine.answer(for: id, in: conversation) else { continue }
                results.append(toolResultMessage(result, for: call))
            }
        }
        return Task { @MainActor in
            for message in results { _ = try? await client.send(message) }
            _ = try? await client.send(.cancel(conversationID: conversation, keepPartial: keepPartial))
            client.close()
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
    private func resilient<T>(_ step: () async throws -> T) async throws -> T {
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
    private func reconnect() async throws {
        reconnects += 1
        client?.close()
        client = nil
        let opened = try await connect(allowFork: false)
        needsResync = true
        for call in opened.pending { latest[call.callID] = call }
        client?.enqueueFirst(opened.pending.map { .toolCall($0) })
        if turnID != nil, !opened.active { settledWhileAway = true }
    }

    private func submit() async throws {
        guard let client else { throw LuunaAgentLinkError.dropped }
        // The same request id on a resubmit after a reconnect: Luuna answers `duplicate` with the same turn.
        let reply = try await client.request(
            .submit(conversationID: conversationID, requestID: requestID, content: run.opening.content))
        guard case .accepted(let turnID, let duplicate) = reply else { throw LuunaAgentEngine.failure(reply) }
        self.turnID = turnID
        // A duplicate while the conversation was idle at the reconnect's `open`: the turn ended while away and no
        // event for it will come, so it is read back from `history` instead of waited for.
        if duplicate, needsResync, !activeAtOpen { settledWhileAway = true }
    }

    // MARK: Following the turn

    private func follow() async throws -> AssistantSession.LoopOutcome {
        while true {
            try Task.checkCancellation()
            if settledWhileAway { return try await resync() }
            let event = try await resilient { try await self.nextEvent() }
            if let outcome = try await handle(event) { return outcome }
        }
    }

    private func nextEvent() async throws -> LuunaAgentEvent {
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

    private func isOurs(_ conversation: String, _ turn: String) -> Bool {
        conversation == conversationID && turn == turnID
    }

    private func failure(_ code: String) -> AgentError {
        LuunaAgentEngine.codeFailure(code, maxToolRounds: configuration.maxToolRounds)
    }

    private func receive(_ message: LuunaAgentAssistantMessage) async throws {
        beginRequest()
        let response = try LuunaAgentEngine.response(content: message.content, message: message)
        finishRequest(response)
        outcome.usage += response.usage
        outcome.contextTokens = response.usage.totalInputTokens
        // Luuna fails such a turn itself (`stopped`) right after this message, so there is nothing to cancel; the
        // `turn_failed` that follows is never read, since this connection closes with the run.
        if let reason = response.stopReason, Self.stoppingReasons.contains(reason) { finished = true }
        try AssistantSession.checkStop(response, provider: .anthropic)
        append(response)
        if let generation, !response.text.isEmpty {
            session.receive(.text(response.text), generation: generation)
            session.receive(.text("\n\n"), generation: generation)
        }
        if response.stopReason == "tool_use", !response.toolUses.isEmpty {
            try await answerRound(response.toolUses)
        }
    }

    private func append(_ response: AgentResponse) {
        outcome.appended.append(AgentMessage(role: .assistant, content: response.replayableContent.map(\.raw)))
        outcome.texts.append(response.text)
        outcome.finalText = response.text
        outcome.model = response.model
    }

    private func beginRequest() {
        guard requestStart == nil else { return }
        requestNumber = (trace?.summary.requests ?? 0) + 1
        session.record(.requestStarted(request: requestNumber), trace: trace)
        requestStart = ContinuousClock.now
    }

    private func finishRequest(_ response: AgentResponse) {
        let duration = requestStart.map { (ContinuousClock.now - $0).timeInterval } ?? 0
        session.record(
            .requestFinished(
                request: requestNumber, stopReason: response.stopReason, model: response.model,
                usage: response.usage, duration: duration),
            trace: trace)
        requestStart = nil
    }

    /// The turn ended normally. An answer with no assistant message is never shown as an empty answer.
    private func complete() throws -> AssistantSession.LoopOutcome {
        finished = true
        guard outcome.appended.contains(where: { $0.role == .assistant }) else {
            throw AgentError(.incomplete, "The Assistant returned an empty answer. Try again.")
        }
        return outcome
    }
}

// Tool rounds and resynchronization.
extension LuunaAgentTurn {
    /// Wait for the parked `tool_call` of every tool use in the message, then run them together and answer each.
    /// Only offered tools not answered before are awaited: Luuna answers calls to tools it did not allow itself.
    private func answerRound(_ uses: [AgentToolUse]) async throws {
        openRound = uses
        let pending = uses.filter { offered.contains($0.name) && engine.answer(for: $0.id, in: conversationID) == nil }
        let awaited = Set(pending.map(\.id))
        while !awaited.isSubset(of: Set(latest.keys)) {
            if settledWhileAway { return }  // the turn ended while disconnected; `follow` re-reads it
            let event = try await resilient { try await self.nextEvent() }
            switch event {
            case .toolCall(let call) where call.conversationID == conversationID:
                latest[call.callID] = call
                if !awaited.contains(call.callID) { try await answer([call], round: nil) }
            case .turnFailed(let conversation, let turn, let code) where isOurs(conversation, turn):
                finished = true
                throw failure(code)
            case .turnFinished, .assistantMessage:
                // Luuna moved on without one of the calls; hand the event back to `follow`.
                client?.enqueueFirst([event])
                return try await answer(uses.compactMap { latest[$0.id] }, round: uses)
            default: continue
            }
        }
        try await answer(uses.compactMap { latest[$0.id] }, round: uses)
    }

    /// Run the calls not answered before (concurrently, through the session's `runTools`), then answer every call,
    /// the earlier ones from the store, each with its newest park token. With `round`, the tool results are appended
    /// to the transcript as one user message in the model's order.
    ///
    /// Results are stored and counted, and progress published, before a Stop is checked: a tool that ran (a vault
    /// write above all) is never forgotten, and `abandon` sends its result before cancelling.
    private func answer(_ calls: [LuunaAgentToolCall], round: [AgentToolUse]?) async throws {
        let fresh = calls.filter { engine.answer(for: $0.callID, in: conversationID) == nil }
        if !fresh.isEmpty {
            let uses = fresh.map { call in
                AgentToolUse(
                    id: call.callID, name: call.name, input: parseJSONObject(call.input) == nil ? nil : call.input)
            }
            let results = await session.runTools(
                uses, runner: runner, earlier: outcome.toolCalls, generation: generation, trace: trace)
            for result in results { engine.store(result, in: conversationID) }
            outcome.toolCalls += results.map(\.call)
        }
        if let round {
            trace?.noteToolRound()
            outcome.appended.append(AgentMessage(role: .user, content: resultBlocks(for: round)))
            openRound = nil
        }
        publishProgress()
        try Task.checkCancellation()
        let before = reconnects
        for call in calls {
            // After a reconnect, the calls still parked were re-offered and are answered from the queue with their
            // new tokens; Luuna already has the result of any call it didn't re-offer.
            guard reconnects == before else { break }
            guard let result = engine.answer(for: call.callID, in: conversationID) else { continue }
            try await send(result, for: latest[call.callID] ?? call)
        }
    }

    /// What the session keeps if the run fails or is stopped now: the turn so far, with a round still being gathered
    /// closed the way Luuna closes it on `cancel {keep_partial: true}`.
    private func publishProgress() {
        guard let progress = run.options.progress else { return }
        var snapshot = outcome
        if let openRound {
            snapshot.appended.append(
                AgentMessage(role: .user, content: resultBlocks(for: openRound, missing: Self.cancelledText)))
        }
        progress.outcome = snapshot
    }

    private func send(_ result: ToolRunResult, for call: LuunaAgentToolCall) async throws {
        do {
            guard let client else { throw LuunaAgentLinkError.dropped }
            let reply = try await client.request(toolResultMessage(result, for: call))
            guard case .toolResultOK = reply else { throw LuunaAgentEngine.failure(reply) }
            acknowledged.insert(call.callID)
        } catch LuunaAgentLinkError.dropped where reconnects < engine.maxReconnects {
            // Luuna re-offers the call (if still parked) on the new connection; it is answered from the store then.
            try await reconnect()
        }
    }

    private func toolResultMessage(_ result: ToolRunResult, for call: LuunaAgentToolCall) -> LuunaAgentOutbound {
        let object = parseJSONObject(result.block) ?? [:]
        return LuunaAgentOutbound.toolResult(
            conversationID: conversationID, callID: call.callID, parkToken: call.parkToken,
            content: object["content"] as? String ?? "", isError: object["is_error"] as? Bool ?? false)
    }

    /// The `tool_result` blocks for `uses`, in order. A call without a stored result gets the error Luuna gave it:
    /// by default the one for a tool its profile doesn't allow.
    private func resultBlocks(for uses: [AgentToolUse], missing: String? = nil) -> [Data] {
        uses.map { use in
            engine.answer(for: use.id, in: conversationID)?.block
                ?? AssistantToolRunner.resultBlock(
                    id: use.id, content: missing ?? "Luuna's profile does not allow \(use.name).", isError: true)
        }
    }

    /// Rebuild this turn from `history` after a reconnect: its assistant messages exactly as Luuna committed them,
    /// each tool round followed by the results this app sent. Usage and tool calls already counted are kept.
    private func resync() async throws -> AssistantSession.LoopOutcome {
        guard let client else { throw LuunaAgentLinkError.dropped }
        let reply = try await client.request(.history(conversationID: conversationID))
        guard case .history(let turns) = reply else { throw LuunaAgentEngine.failure(reply) }
        guard let turn = turns.first(where: { $0.turnID == turnID }) else { throw LuunaAgentLinkError.malformed }
        let responses = try turn.assistant.map { try Self.historyResponse($0) }
        switch turn.state ?? "" {
        case "failed":
            finished = true
            throw failure(of: responses)
        case "cancelled", "cancelled_partial":
            finished = true
            throw AgentError(.incomplete, "Luuna cancelled this answer before it finished. Ask again.")
        default:
            break
        }
        var rebuilt = AssistantSession.LoopOutcome(appended: [run.opening])
        rebuilt.toolCalls = outcome.toolCalls
        rebuilt.usage = outcome.usage
        rebuilt.contextTokens = outcome.contextTokens
        outcome = rebuilt
        openRound = nil
        for response in responses {
            append(response)
            if !response.toolUses.isEmpty {
                outcome.appended.append(AgentMessage(role: .user, content: resultBlocks(for: response.toolUses)))
            }
        }
        return try complete()
    }

    /// Why a turn `history` lists as failed ended; `history` carries no code, so it is read from the last message.
    private func failure(of responses: [AgentResponse]) -> Error {
        guard let last = responses.last, let reason = last.stopReason else { return failure("provider_error") }
        if Self.stoppingReasons.contains(reason) {
            do {
                try AssistantSession.checkStop(last, provider: .anthropic)
            } catch {
                return error
            }
        }
        if reason == "tool_use", responses.count > configuration.maxToolRounds { return failure("tool_limit") }
        return failure("provider_error")
    }

    /// One raw assistant message of `history`: its content blocks unchanged, with its stop reason.
    private static func historyResponse(_ message: Data) throws -> AgentResponse {
        guard let members = RawJSON.members(of: message), let bytes = members["content"],
            let content = RawJSON.elements(of: bytes)
        else { throw LuunaAgentLinkError.malformed }
        let response = try LuunaAgentEngine.response(content: content, message: nil)
        let object = parseJSONObject(message) ?? [:]
        let category = (object["stop_details"] as? [String: Any])?["category"] as? String
        return AgentResponse(
            id: nil, model: object["model"] as? String, stopReason: object["stop_reason"] as? String,
            stopDetails: category.map { AgentStopDetails(category: $0, explanation: nil) },
            content: response.content, usage: AgentUsage())
    }
}
