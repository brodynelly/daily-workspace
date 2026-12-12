import DailyCore
import XCTest

@testable import DailyWorkspace

/// A Keychain stand-in whose delete can be refused.
private final class StubbornKeyStore: APIKeyStore, @unchecked Sendable {
    var key: String?
    var refusesDelete = false

    func read() throws -> String? { key }

    func save(_ key: String) throws {
        if key.isEmpty, refusesDelete { throw CocoaError(.fileWriteNoPermission) }
        self.key = key.isEmpty ? nil : key
    }
}

/// Saved chats: a reopened chat's saved transcript survives a follow-up in another context, and a deleted chat
/// leaves the list only once its file (and for Delete all history, the key) is gone.
@MainActor
final class AssistantChatHistoryTests: XCTestCase {
    private func makeSession(
        _ transport: FakeAgentTransport, now: Date = AssistantTestClock.now
    ) -> AssistantSession {
        let keys = FakeKeyStore()
        keys.key = "sk-ant-test"
        var configuration = AssistantTestClock.configuration
        configuration.now = { now }
        return AssistantSession(
            transport: transport, keyStore: keys, context: FakeAssistantContext(),
            configuration: configuration, isEnabled: true)
    }

    private func makeArchive(_ folder: URL, keys: APIKeyStore) -> ConversationArchive {
        ConversationArchive(
            folder: folder, keyStore: keys, isEnabled: { true }, retentionDays: { 30 },
            now: { AssistantTestClock.now.addingTimeInterval(60) })
    }

    private func conversation(_ question: String, at date: Date = AssistantTestClock.now) -> AssistantConversation {
        let turn = AssistantTurn(
            id: UUID(), question: question, answer: "An answer.", finalAnswer: "An answer.", toolCalls: [],
            askedAt: date, fallbackModel: nil)
        return AssistantConversation(
            id: UUID(), turns: [turn], transcript: [], provider: .anthropic, model: "claude-opus-5-5",
            contextFingerprint: "context", startedAt: date, archivedAt: date)
    }

    /// Make `folder` refuse deletions until `unlock`; it is unlocked after the test either way.
    private func lock(_ folder: URL) throws {
        try XCTSkipIf(getuid() == 0, "root ignores folder permissions")
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        addTeardownBlock { [folder] in
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
        }
    }

    private func unlock(_ folder: URL) throws {
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
    }

    // MARK: Restore

    func testAFollowUpInAnotherContextLeavesTheReopenedChatsSavedTranscriptIntact() async throws {
        let transport = FakeAgentTransport([
            .success(agentResponse([.text("Hi.")], stop: "end_turn")),
            .failure(AgentError(.incomplete, "The connection dropped.", shouldRetry: false)),
            .success(agentResponse([.text("Fresh context.")], stop: "end_turn")),
            .success(agentResponse([.text("Replayed.")], stop: "end_turn")),
        ])
        let session = makeSession(transport)
        let folder = try makeTemporaryVault(self)
        let keys = FakeKeyStore()
        let archive = makeArchive(folder, keys: keys)
        session.onSave = { conversation, _ in archive.save(conversation) }
        session.startNewConversation(vaultAgents: nil, identity: "vault-a")
        session.send("Hello")
        await session.waitForCompletion()
        let original = try XCTUnwrap(archive.conversation(session.conversationID))
        XCTAssertFalse(original.transcript.isEmpty)

        session.startNewConversation(vaultAgents: nil, identity: "vault-b")
        XCTAssertFalse(session.restore(original))
        XCTAssertEqual(session.conversationID, original.id, "reopening alone saves nothing")
        session.send("Follow up")
        await session.waitForCompletion()
        XCTAssertEqual(session.error, "The connection dropped.")
        let continued = session.conversationID
        XCTAssertNotEqual(continued, original.id, "the follow-up continues as a new conversation")
        session.send("Try again")
        await session.waitForCompletion()
        XCTAssertNil(session.error)
        XCTAssertEqual(session.conversationID, continued, "only the first follow-up starts a new conversation")

        let reopened = makeArchive(folder, keys: keys)
        await reopened.load()
        let kept = try XCTUnwrap(reopened.conversation(original.id))
        XCTAssertEqual(kept.transcript, original.transcript, "its tool calls and thinking replay byte-for-byte")
        XCTAssertEqual(kept.turns, original.turns)
        XCTAssertNil(kept.interruptedQuestion)
        XCTAssertEqual(reopened.conversation(continued)?.turns.map(\.question), ["Hello", "Try again"])

        // In its own context the chat still resumes in place and replays its transcript.
        session.startNewConversation(vaultAgents: nil, identity: "vault-a")
        XCTAssertTrue(session.restore(kept))
        session.send("Same context")
        await session.waitForCompletion()
        XCTAssertNil(session.error)
        XCTAssertEqual(session.conversationID, original.id)
        XCTAssertEqual(transport.requests.last?.messages.count, original.transcript.count + 1)
    }

    func testAFiledCopyOfAChatReopenedInAnotherContextStillLeavesItsSavedTranscriptIntact() async throws {
        let transport = FakeAgentTransport([
            .success(agentResponse([.text("Hi.")], stop: "end_turn")),
            .success(agentResponse([.text("Fresh context.")], stop: "end_turn")),
        ])
        let session = makeSession(transport)
        let folder = try makeTemporaryVault(self)
        let keys = FakeKeyStore()
        let archive = makeArchive(folder, keys: keys)
        session.onSave = { conversation, _ in archive.save(conversation) }
        session.startNewConversation(vaultAgents: nil, identity: "vault-a")
        session.send("Hello")
        await session.waitForCompletion()
        let original = try XCTUnwrap(archive.conversation(session.conversationID))

        session.startNewConversation(vaultAgents: nil, identity: "vault-b")
        XCTAssertFalse(session.restore(original))
        // The Quick Panel files the open chat into CHATS before opening another, and may reopen that copy later.
        let copy = try XCTUnwrap(session.archivedConversation())
        XCTAssertEqual(copy.id, original.id)
        XCTAssertEqual(copy.transcript, original.transcript, "the copy is the chat as saved, not its emptied context")
        XCTAssertEqual(copy.contextFingerprint, original.contextFingerprint)
        XCTAssertEqual(copy.model, original.model)
        XCTAssertFalse(session.restore(copy), "the copy still belongs to its own context")
        session.send("Follow up")
        await session.waitForCompletion()
        XCTAssertNil(session.error)
        XCTAssertNotEqual(session.conversationID, original.id)

        let reopened = makeArchive(folder, keys: keys)
        await reopened.load()
        let kept = try XCTUnwrap(reopened.conversation(original.id))
        XCTAssertEqual(kept.transcript, original.transcript)
        XCTAssertEqual(kept.turns, original.turns)
    }

    func testForkStartSurvivesFailureRetryFilingAndArchiveReload() async throws {
        let originalSession = makeSession(
            FakeAgentTransport([
                .success(agentResponse([.text("Original answer.")], stop: "end_turn"))
            ]))
        originalSession.send("Opening question")
        await originalSession.waitForCompletion()
        let original = try XCTUnwrap(originalSession.archivedConversation())
        let continuationStart = original.startedAt.addingTimeInterval(30)
        let session = makeSession(
            FakeAgentTransport([
                .failure(AgentError(.incomplete, "Failed.", shouldRetry: false)),
                .success(agentResponse([.text("Retry answer.")], stop: "end_turn")),
                .success(agentResponse([.text("Next answer.")], stop: "end_turn")),
            ]), now: continuationStart)
        let folder = try makeTemporaryVault(self)
        let keys = FakeKeyStore()
        let archive = makeArchive(folder, keys: keys)
        archive.save(original)
        var saves: [AssistantConversation] = []
        session.onSave = { chat, _ in
            saves.append(chat)
            archive.save(chat)
        }
        session.setModel("another-model")
        XCTAssertFalse(session.restore(original))
        XCTAssertEqual(session.conversationStartedAt, original.startedAt)
        let untouched = try XCTUnwrap(session.archivedConversation())
        XCTAssertEqual(untouched.transcript, original.transcript)
        XCTAssertEqual(untouched.startedAt, original.startedAt)
        XCTAssertEqual(untouched.contextFingerprint, original.contextFingerprint)

        session.send("Follow up")
        let forkID = session.conversationID
        XCTAssertNotEqual(forkID, original.id)
        XCTAssertEqual(saves.first?.id, forkID, "identity changes before the interrupted save")
        await session.waitForCompletion()
        XCTAssertNotNil(session.error)
        XCTAssertEqual(session.conversationStartedAt, continuationStart)
        session.send("Retry")
        await session.waitForCompletion()
        XCTAssertEqual(session.conversationID, forkID)
        let filed = try XCTUnwrap(session.archivedConversation())
        XCTAssertEqual(filed.startedAt, continuationStart)
        XCTAssertEqual(filed.turns.first?.askedAt, original.turns.first?.askedAt)
        session.leaveConversation()
        XCTAssertNil(session.conversationStartedAt)
        XCTAssertTrue(session.restore(filed))
        session.send("Continue in place")
        await session.waitForCompletion()
        XCTAssertEqual(session.conversationID, forkID)
        XCTAssertTrue(saves.allSatisfy { $0.startedAt == continuationStart })

        let reloaded = makeArchive(folder, keys: keys)
        await reloaded.load()
        let kept = try XCTUnwrap(reloaded.conversation(original.id))
        XCTAssertEqual(kept.startedAt, original.startedAt)
        XCTAssertEqual(kept.turns, original.turns)
        XCTAssertEqual(kept.transcript, original.transcript)
        let fork = try XCTUnwrap(reloaded.conversation(forkID))
        XCTAssertEqual(fork.startedAt, continuationStart)
        XCTAssertEqual(fork.turns.first, original.turns.first)
        XCTAssertTrue(session.restore(fork))
        XCTAssertEqual(session.conversationStartedAt, continuationStart)
    }
}

// MARK: Delete

extension AssistantChatHistoryTests {
    func testAReplacementThatCannotBeSavedKeepsThePreviouslySavedChatListed() throws {
        let folder = try makeTemporaryVault(self)
        let archive = makeArchive(folder, keys: FakeKeyStore())
        let chat = conversation("Private question")
        archive.save(chat)
        let file = folder.appendingPathComponent("\(chat.id.uuidString).chat")
        let before = try Data(contentsOf: file)

        try lock(folder)
        var replacement = chat
        replacement.interruptedQuestion = "Follow-up"
        archive.save(replacement)

        XCTAssertEqual(archive.conversations.map(\.id), [chat.id])
        XCTAssertNil(archive.conversations.first?.interruptedQuestion)
        XCTAssertNotNil(archive.storageError)
        XCTAssertEqual(try Data(contentsOf: file), before)
    }

    func testAnInterruptedChatStaysListedWhenCleanupCannotRemoveItsFile() throws {
        let folder = try makeTemporaryVault(self)
        let archive = makeArchive(folder, keys: FakeKeyStore())
        var chat = AssistantConversation(
            id: UUID(), turns: [], transcript: [], provider: .anthropic, model: "claude-opus-5-5",
            contextFingerprint: "context", startedAt: AssistantTestClock.now, archivedAt: AssistantTestClock.now)
        chat.interruptedQuestion = "Failed question"
        archive.save(chat)
        chat.interruptedQuestion = nil

        try lock(folder)
        archive.save(chat)
        XCTAssertEqual(archive.conversations.first?.interruptedQuestion, "Failed question")
        XCTAssertNotNil(archive.storageError)

        try unlock(folder)
        archive.save(chat)
        XCTAssertTrue(archive.conversations.isEmpty)
        XCTAssertNil(archive.storageError)
    }

    func testDeleteKeepsAChatListedUntilItsFileIsGone() throws {
        let folder = try makeTemporaryVault(self)
        let archive = makeArchive(folder, keys: FakeKeyStore())
        let chat = conversation("Private question")
        archive.save(chat)
        let file = folder.appendingPathComponent("\(chat.id.uuidString).chat")
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))

        try lock(folder)
        XCTAssertFalse(archive.delete(chat.id))
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        XCTAssertEqual(archive.conversations.map(\.id), [chat.id], "a chat still on disk stays listed")
        XCTAssertNotNil(archive.storageError)

        try unlock(folder)
        XCTAssertTrue(archive.delete(chat.id), "Delete can be tried again")
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertTrue(archive.conversations.isEmpty)
        XCTAssertNil(archive.storageError)
        XCTAssertTrue(archive.delete(chat.id), "a file that is already gone counts as deleted")
    }

    func testDeleteAllReportsWhatItCouldNotDeleteAndCanBeTriedAgain() throws {
        let folder = try makeTemporaryVault(self)
        let keys = StubbornKeyStore()
        let archive = makeArchive(folder, keys: keys)
        var cleared = 0
        archive.onDeleteAll = { cleared += 1 }
        let chats = [conversation("One"), conversation("Two")]
        for chat in chats { archive.save(chat) }
        XCTAssertNotNil(keys.key)

        try lock(folder)
        keys.refusesDelete = true
        XCTAssertFalse(archive.deleteAll())
        XCTAssertEqual(Set(archive.conversations.map(\.id)), Set(chats.map(\.id)), "chats still on disk stay listed")
        XCTAssertEqual(archive.unreadable, 0)
        XCTAssertNotNil(keys.key, "the key is still in the Keychain")
        let error = try XCTUnwrap(archive.deleteAllError)
        XCTAssertTrue(error.contains("2 saved chats could not be deleted"), error)
        XCTAssertTrue(error.contains("Keychain"), error)
        XCTAssertEqual(cleared, 1, "the open chat is cleared at once")
        XCTAssertTrue(chats.allSatisfy { archive.wasDeleted($0) }, "nothing deleted is saved again")

        // An unrelated save or delete that succeeds leaves what Delete all history left on show.
        try unlock(folder)
        let later = conversation("Three", at: AssistantTestClock.now.addingTimeInterval(3_600))
        archive.save(later)
        XCTAssertNil(archive.storageError)
        XCTAssertTrue(archive.delete(later.id))
        XCTAssertEqual(archive.deleteAllError, error)

        keys.refusesDelete = false
        XCTAssertTrue(archive.deleteAll())
        XCTAssertTrue(archive.conversations.isEmpty)
        XCTAssertNil(archive.deleteAllError)
        XCTAssertNil(archive.storageError)
        XCTAssertNil(keys.key)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [])
    }
}
