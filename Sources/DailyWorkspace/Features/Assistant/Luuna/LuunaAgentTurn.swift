import DailyCore
import Foundation

/// One question on the Luuna engine: connect, open (forking on `context_changed`), submit, then follow events until
/// the turn ends, running each parked tool call in the app. A dropped stream is reconnected (`open` with the
/// conversation id answers the calls still parked); after one, the turn's assistant messages are re-read from
/// `history` so nothing sent while away is missing from the transcript.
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
    /// A reconnect found the turn already over.
    private var settledWhileAway = false
    private var finished = false
    private var requestNumber = 0
    private var requestStart: ContinuousClock.Instant?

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
            // An earlier run of this chat was interrupted; its local turn was dropped, so its Luuna turn is too.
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

    /// After a failure or Stop: ask Luuna to cancel a turn still running, then close. Never awaited, so a stopped
    /// answer returns at once.
    func abandon() {
        guard let client else { return }
        self.client = nil
        guard !finished, turnID != nil, !conversationID.isEmpty else {
            client.close()
            return
        }
        let conversation = conversationID
        Task { @MainActor in
            _ = try? await client.send(.cancel(conversationID: conversation))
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
        guard case .helloOK = hello else { throw LuunaAgentEngine.failure(hello) }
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
        return Opened(active: !pending.isEmpty || ["running", "parked"].contains(state), pending: pending)
    }

    private func openMessage(_ conversation: String?) -> LuunaAgentOpen {
        LuunaAgentOpen(
            conversationID: conversation, system: LuunaAgentOpen.systemText(session.system),
            tools: AssistantTool.enabledDefinitions(configuration.enabledTools).map(LuunaAgentOpen.wireTool),
            model: configuration.model, maxOutputTokens: configuration.maxTokens, effort: run.options.effort)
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

    private func reconnect() async throws {
        reconnects += 1
        client?.close()
        client = nil
        let opened = try await connect(allowFork: false)
        needsResync = true
        client?.enqueueFirst(opened.pending.map { .toolCall($0) })
        if turnID != nil, !opened.active { settledWhileAway = true }
    }

    private func submit() async throws {
        guard let client else { throw LuunaAgentLinkError.dropped }
        // The same request id on a resubmit after a reconnect: Luuna answers `duplicate` with the same turn.
        let reply = try await client.request(
            .submit(conversationID: conversationID, requestID: requestID, content: run.opening.content))
        guard case .accepted(let turnID, _) = reply else { throw LuunaAgentEngine.failure(reply) }
        self.turnID = turnID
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
    /// (deduplicated), since a parked call must never be left waiting.
    private func handle(_ event: LuunaAgentEvent) async throws -> AssistantSession.LoopOutcome? {
        switch event {
        case .toolCall(let call) where call.conversationID == conversationID:
            try await answer([call], round: nil)
        case .turnStarted(let conversation, let turn, _) where isOurs(conversation, turn):
            beginRequest()
        case .textDelta(let conversation, let turn, let text) where isOurs(conversation, turn):
            beginRequest()
            if let generation { session.receive(.text(text), generation: generation) }
        case .assistantMessage(let message) where isOurs(message.conversationID, message.turnID):
            try await receive(message)
        case .turnFinished(let conversation, let turn, _, _, _) where isOurs(conversation, turn):
            if needsResync { return try await resync() }
            return try complete()
        case .turnFailed(let conversation, let turn, let code) where isOurs(conversation, turn):
            finished = true
            throw LuunaAgentEngine.codeFailure(code)
        default:
            break
        }
        return nil
    }

    private func isOurs(_ conversation: String, _ turn: String) -> Bool {
        conversation == conversationID && turn == turnID
    }

    private func receive(_ message: LuunaAgentAssistantMessage) async throws {
        beginRequest()
        let response = try LuunaAgentEngine.response(content: message.content, message: message)
        finishRequest(response)
        outcome.usage += response.usage
        outcome.contextTokens = response.usage.totalInputTokens
        try AssistantSession.checkStop(response, provider: .anthropic)
        append(response)
        if let generation, !response.text.isEmpty { session.receive(.text("\n\n"), generation: generation) }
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
        let pending = uses.filter { offered.contains($0.name) && engine.answer(for: $0.id, in: conversationID) == nil }
        let awaited = Set(pending.map(\.id))
        var calls: [String: LuunaAgentToolCall] = [:]
        while !awaited.isSubset(of: Set(calls.keys)) {
            if settledWhileAway { return }  // the turn ended while disconnected; `follow` re-reads it
            let event = try await resilient { try await self.nextEvent() }
            switch event {
            case .toolCall(let call) where awaited.contains(call.callID): calls[call.callID] = call
            case .toolCall(let call) where call.conversationID == conversationID: try await answer([call], round: nil)
            case .turnFailed(let conversation, let turn, let code) where isOurs(conversation, turn):
                finished = true
                throw LuunaAgentEngine.codeFailure(code)
            case .turnFinished, .assistantMessage:
                // Luuna moved on without one of the calls; hand the event back to `follow`.
                client?.enqueueFirst([event])
                return try await answer(uses.compactMap { calls[$0.id] }, round: uses)
            default: continue
            }
        }
        try await answer(uses.compactMap { calls[$0.id] }, round: uses)
    }

    /// Run the calls not answered before (concurrently, through the session's `runTools`), store each result
    /// before sending it, then answer every call, the earlier ones from the store. With `round`, the tool results
    /// are appended to the transcript as one user message in the model's order.
    private func answer(_ calls: [LuunaAgentToolCall], round: [AgentToolUse]?) async throws {
        let fresh = calls.filter { engine.answer(for: $0.callID, in: conversationID) == nil }
        if !fresh.isEmpty {
            let uses = fresh.map { call in
                AgentToolUse(
                    id: call.callID, name: call.name, input: parseJSONObject(call.input) == nil ? nil : call.input)
            }
            let results = await session.runTools(
                uses, runner: runner, earlier: outcome.toolCalls, generation: generation, trace: trace)
            // A stopped run leaves the calls parked (and cancels the turn) rather than storing "stopped" results.
            try Task.checkCancellation()
            for result in results { engine.store(result, in: conversationID) }
            outcome.toolCalls += results.map(\.call)
        }
        for call in calls {
            guard let result = engine.answer(for: call.callID, in: conversationID) else { continue }
            try await send(result, for: call)
        }
        guard let round else { return }
        trace?.noteToolRound()
        outcome.appended.append(AgentMessage(role: .user, content: resultBlocks(for: round)))
        run.options.progress?.outcome = outcome
    }

    private func send(_ result: ToolRunResult, for call: LuunaAgentToolCall) async throws {
        let object = parseJSONObject(result.block) ?? [:]
        let message = LuunaAgentOutbound.toolResult(
            conversationID: conversationID, callID: call.callID, parkToken: call.parkToken,
            content: object["content"] as? String ?? "", isError: object["is_error"] as? Bool ?? false)
        do {
            guard let client else { throw LuunaAgentLinkError.dropped }
            let reply = try await client.request(message)
            guard case .toolResultOK = reply else { throw LuunaAgentEngine.failure(reply) }
        } catch LuunaAgentLinkError.dropped where reconnects < engine.maxReconnects {
            // Luuna re-sends the call (still parked) on the new connection; it is answered from the store then.
            try await reconnect()
        }
    }

    /// The `tool_result` blocks for `uses`, in order. A call Luuna answered itself gets the error it was told.
    private func resultBlocks(for uses: [AgentToolUse]) -> [Data] {
        uses.map { use in
            engine.answer(for: use.id, in: conversationID)?.block
                ?? AssistantToolRunner.resultBlock(
                    id: use.id, content: "Luuna's profile does not allow \(use.name).", isError: true)
        }
    }

    /// Rebuild this turn from `history` after a reconnect: its assistant messages exactly as Luuna committed them,
    /// each tool round followed by the results this app sent. Usage and tool calls already counted are kept.
    private func resync() async throws -> AssistantSession.LoopOutcome {
        guard let client else { throw LuunaAgentLinkError.dropped }
        let reply = try await client.request(.history(conversationID: conversationID))
        guard case .history(let turns) = reply else { throw LuunaAgentEngine.failure(reply) }
        guard let turn = turns.first(where: { $0.turnID == turnID }) else { throw LuunaAgentLinkError.malformed }
        if turn.state == "failed" {
            finished = true
            throw LuunaAgentEngine.codeFailure("provider_error")
        }
        var rebuilt = AssistantSession.LoopOutcome(appended: [run.opening])
        rebuilt.toolCalls = outcome.toolCalls
        rebuilt.usage = outcome.usage
        rebuilt.contextTokens = outcome.contextTokens
        outcome = rebuilt
        for message in turn.assistant {
            guard let members = RawJSON.members(of: message), let bytes = members["content"],
                let content = RawJSON.elements(of: bytes)
            else { throw LuunaAgentLinkError.malformed }
            let response = try LuunaAgentEngine.response(content: content, message: nil)
            append(response)
            if !response.toolUses.isEmpty {
                outcome.appended.append(AgentMessage(role: .user, content: resultBlocks(for: response.toolUses)))
            }
        }
        return try complete()
    }
}
