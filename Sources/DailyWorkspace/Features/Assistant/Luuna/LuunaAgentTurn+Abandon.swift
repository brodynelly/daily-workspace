import DailyCore
import Foundation

// Cancelling a turn after a failure or Stop.
extension LuunaAgentTurn {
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
        let engine = self.engine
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
}
