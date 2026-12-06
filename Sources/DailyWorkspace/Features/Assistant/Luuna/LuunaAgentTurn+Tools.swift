import DailyCore
import Foundation

// Tool rounds and resynchronization.
extension LuunaAgentTurn {
    /// Wait for the parked `tool_call` of every tool use in the message, then run them together and answer each.
    /// Only offered tools not answered before are awaited: Luuna answers calls to tools it did not allow itself.
    func answerRound(_ uses: [AgentToolUse]) async throws {
        openRound = uses
        let pending = uses.filter { offered.contains($0.name) && engine.answer(for: $0.id, in: conversationID) == nil }
        let awaited = Set(pending.map(\.id))
        while !awaited.isSubset(of: Set(latest.keys)) {
            // nil: the turn ended while disconnected; `follow` re-reads it from `history`.
            guard let event = try await resilient({ try await self.nextEvent() }) else { return }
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
    func answer(_ calls: [LuunaAgentToolCall], round: [AgentToolUse]?) async throws {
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
    func publishProgress() {
        guard let progress = run.options.progress else { return }
        var snapshot = outcome
        if let openRound {
            snapshot.appended.append(
                AgentMessage(role: .user, content: resultBlocks(for: openRound, missing: Self.cancelledText)))
        }
        progress.outcome = snapshot
    }

    func send(_ result: ToolRunResult, for call: LuunaAgentToolCall) async throws {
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

    func toolResultMessage(_ result: ToolRunResult, for call: LuunaAgentToolCall) -> LuunaAgentOutbound {
        let object = parseJSONObject(result.block) ?? [:]
        return LuunaAgentOutbound.toolResult(
            conversationID: conversationID, callID: call.callID, parkToken: call.parkToken,
            content: object["content"] as? String ?? "", isError: object["is_error"] as? Bool ?? false)
    }

    /// The `tool_result` blocks for `uses`, in order. A call without a stored result gets the error Luuna gave it:
    /// by default the one for a tool its profile doesn't allow.
    func resultBlocks(for uses: [AgentToolUse], missing: String? = nil) -> [Data] {
        uses.map { use in
            engine.answer(for: use.id, in: conversationID)?.block
                ?? AssistantToolRunner.resultBlock(
                    id: use.id, content: missing ?? "Luuna's profile does not allow \(use.name).", isError: true)
        }
    }

    /// Rebuild this turn from `history` after a reconnect: its assistant messages exactly as Luuna committed them,
    /// each tool round followed by the results this app sent. Usage and tool calls already counted are kept.
    func resync() async throws -> AssistantSession.LoopOutcome {
        guard let client else { throw LuunaAgentLinkError.dropped }
        let reply = try await client.request(.history(conversationID: conversationID, turnID: turnID))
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
        rebuild(from: responses, leavingLastRoundOpen: false)
        return try complete()
    }

    /// After a reconnect re-offered a call whose message never arrived: rebuild the turn so far from `history`, with
    /// a last round still waiting for results left open, and publish it. Best effort: the final `resync` reads it
    /// again, and a failure here only leaves the snapshot as it was.
    func recoverRounds() async {
        guard let client, let turnID else { return }
        let request = LuunaAgentOutbound.history(conversationID: conversationID, turnID: turnID)
        guard case .history(let turns)? = try? await client.request(request),
            let turn = turns.first(where: { $0.turnID == turnID }),
            let responses = try? turn.assistant.map({ try Self.historyResponse($0) })
        else { return }
        rebuild(from: responses, leavingLastRoundOpen: true)
        publishProgress()
    }

    /// The turn's assistant messages exactly as Luuna committed them, each tool round followed by the results this
    /// app sent. Usage and tool calls already counted are kept. Messages received as events are already counted; the
    /// rest are new requests, told apart by the provider's message id, since a message can be missed in the middle
    /// of a turn, not only at its end.
    private func rebuild(from responses: [AgentResponse], leavingLastRoundOpen: Bool) {
        var rebuilt = AssistantSession.LoopOutcome(appended: [run.opening])
        rebuilt.toolCalls = outcome.toolCalls
        rebuilt.usage = outcome.usage
        rebuilt.contextTokens = outcome.contextTokens
        outcome = rebuilt
        openRound = nil
        for (index, response) in responses.enumerated() {
            if response.id.map({ !receivedMessageIDs.contains($0) }) ?? true {
                beginRequest()
                finishRequest(response)
                outcome.usage += response.usage
                if let id = response.id { receivedMessageIDs.insert(id) }
            }
            // The last message's request sets the context size, whether or not it was received as an event.
            if response.usage.totalInputTokens > 0 { outcome.contextTokens = response.usage.totalInputTokens }
            append(response)
            guard !response.toolUses.isEmpty else { continue }
            let unanswered = response.toolUses.contains {
                offered.contains($0.name) && engine.answer(for: $0.id, in: conversationID) == nil
            }
            if leavingLastRoundOpen, index == responses.count - 1, unanswered {
                openRound = response.toolUses
            } else {
                outcome.appended.append(AgentMessage(role: .user, content: resultBlocks(for: response.toolUses)))
            }
        }
    }

    /// A round whose results were gathered outside `answerRound` (calls re-offered after a reconnect) ends when the
    /// next assistant message arrives: its results go in first, in the model's order.
    func closeOpenRound() {
        guard let round = openRound else { return }
        trace?.noteToolRound()
        outcome.appended.append(AgentMessage(role: .user, content: resultBlocks(for: round)))
        openRound = nil
    }

    /// Why a turn `history` lists as failed ended; `history` carries no code, so it is read from the last message.
    func failure(of responses: [AgentResponse]) -> Error {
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
    static func historyResponse(_ message: Data) throws -> AgentResponse {
        guard let members = RawJSON.members(of: message), let bytes = members["content"],
            let content = RawJSON.elements(of: bytes)
        else { throw LuunaAgentLinkError.malformed }
        let response = try LuunaAgentEngine.response(content: content, message: nil)
        let object = parseJSONObject(message) ?? [:]
        let category = (object["stop_details"] as? [String: Any])?["category"] as? String
        let counts = (object["usage"] as? [String: Any] ?? [:]).compactMapValues { ($0 as? NSNumber)?.intValue }
        return AgentResponse(
            id: object["id"] as? String, model: object["model"] as? String,
            stopReason: object["stop_reason"] as? String,
            stopDetails: category.map { AgentStopDetails(category: $0, explanation: nil) },
            content: response.content, usage: LuunaAgentEngine.usage(counts))
    }
}
