import DailyCore
import XCTest

@testable import DailyWorkspace

@MainActor
final class QuickPanelAIChatsTests: XCTestCase {
    private func makePanel(answers: Int, directory: WorkspaceDirectory? = nil) -> (QuickPanelController, AppModel) {
        let keys = FakeKeyStore()
        keys.key = "sk-ant-test"
        let transport = FakeAgentTransport(
            (0..<answers).map { .success(agentResponse([.text("Answer \($0 + 1).")], stop: "end_turn")) })
        let model = AppModel(
            dependencies: .test(directory: directory, agentTransport: transport, assistantKeys: keys) {
                $0.assistantEnabled = true
                $0.assistantProvider = .anthropic
            })
        let panel = QuickPanelController()
        panel.model = model
        return (panel, model)
    }

    func testOpeningAIPageFilesThePreviousChatAndStepsBetweenChats() async throws {
        let (panel, model) = makePanel(answers: 2)
        model.assistant.send("First question")
        await model.assistant.waitForCompletion()
        XCTAssertEqual(model.assistant.turns.count, 1)

        panel.toggleAIPopup()
        XCTAssertTrue(model.assistant.turns.isEmpty, "The AI page opens on a fresh chat")
        XCTAssertEqual(panel.aiPopup.chats.map(\.title), ["First question"])

        model.assistant.send("Second question")
        await model.assistant.waitForCompletion()
        XCTAssertTrue(panel.handleKey(keyCode: 33, characters: "[", modifiers: .command))
        XCTAssertEqual(model.assistant.turns.first?.question, "First question")
        XCTAssertFalse(model.assistant.transcript.isEmpty, "Same model: the context is replayed unchanged")
        XCTAssertEqual(panel.aiPopup.chats.map(\.title), ["Second question"])

        XCTAssertTrue(panel.handleKey(keyCode: 30, characters: "]", modifiers: .command))
        XCTAssertEqual(model.assistant.turns.first?.question, "Second question")
    }

    func testChatsPaneOpensAndRemovesEarlierChats() async throws {
        let (panel, model) = makePanel(answers: 1)
        model.assistant.send("Old question")
        await model.assistant.waitForCompletion()
        panel.toggleAIPopup()
        XCTAssertTrue(panel.handleKey(keyCode: 4, characters: "h", modifiers: .control))
        XCTAssertEqual(panel.aiPopup.section, .chats)
        XCTAssertTrue(panel.handleKey(keyCode: 38, characters: "j"))
        XCTAssertEqual(panel.aiPopup.chatIndex, 1)
        XCTAssertTrue(panel.handleKey(keyCode: 36))
        XCTAssertEqual(model.assistant.turns.first?.question, "Old question")
        XCTAssertEqual(panel.aiPopup.section, .conversation)
        XCTAssertTrue(panel.aiPopup.chats.isEmpty, "The empty fresh chat is not filed")

        XCTAssertTrue(panel.handleKey(keyCode: 45, characters: "n", modifiers: .command))
        XCTAssertEqual(panel.aiPopup.chats.count, 1)
        panel.aiPopup.section = .chats
        panel.aiPopup.chatIndex = 1
        XCTAssertTrue(panel.handleKey(keyCode: 7, characters: "x"))
        XCTAssertTrue(panel.aiPopup.chats.isEmpty)
    }

    func testAChatWhoseSavedFileCannotBeDeletedStaysInChatsWithWhy() async throws {
        try XCTSkipIf(getuid() == 0, "root ignores folder permissions")
        let directory = WorkspaceDirectory(url: try makeTemporaryVault(self))
        let (panel, model) = makePanel(answers: 1, directory: directory)
        model.assistant.send("Old question")
        await model.assistant.waitForCompletion()
        panel.toggleAIPopup()
        XCTAssertEqual(panel.aiPopup.chats.map(\.title), ["Old question"])
        let folder = directory.agentConversationsFolder
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).count, 1)

        // A read-only folder keeps the saved file from being deleted.
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        addTeardownBlock { [folder] in
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
        }
        panel.aiPopup.section = .chats
        panel.aiPopup.chatIndex = 1
        XCTAssertTrue(panel.handleKey(keyCode: 7, characters: "x"))
        XCTAssertEqual(panel.aiPopup.chats.map(\.title), ["Old question"], "a chat still on disk stays in CHATS")
        XCTAssertNotNil(panel.aiPopup.notice)
        XCTAssertEqual(panel.aiPopup.notice, model.conversationArchive.storageError)

        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
        XCTAssertTrue(panel.handleKey(keyCode: 7, characters: "x"), "x can be tried again")
        XCTAssertTrue(panel.aiPopup.chats.isEmpty)
        XCTAssertNil(panel.aiPopup.notice)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [])
    }

    func testSteppingChatsNeverSavesOverAChatReopenedUnderAnotherModel() async throws {
        let directory = WorkspaceDirectory(url: try makeTemporaryVault(self))
        let (panel, model) = makePanel(answers: 3, directory: directory)
        let assistant = model.assistant
        assistant.send("First question")
        await assistant.waitForCompletion()
        let first = try XCTUnwrap(model.conversationArchive.conversation(assistant.conversationID))
        XCTAssertFalse(first.transcript.isEmpty)
        panel.toggleAIPopup()
        assistant.send("Second question")
        await assistant.waitForCompletion()
        assistant.setModel("claude-other")
        panel.fileSavedChats(from: model)
        XCTAssertEqual(Set(panel.aiPopup.chats.map(\.title)), ["First question", "Second question"])

        panel.openAIChat(first.id)
        XCTAssertTrue(assistant.transcript.isEmpty, "another model: the answers show, the context does not replay")
        // ⌘] files the open chat into CHATS and opens the newer one; ⌘[ reopens the filed copy.
        XCTAssertTrue(panel.handleKey(keyCode: 30, characters: "]", modifiers: .command))
        XCTAssertEqual(assistant.turns.first?.question, "Second question")
        XCTAssertTrue(panel.handleKey(keyCode: 33, characters: "[", modifiers: .command))
        XCTAssertEqual(assistant.turns.first?.question, "First question")
        assistant.send("Follow up")
        await assistant.waitForCompletion()

        XCTAssertNotEqual(assistant.conversationID, first.id, "the follow-up continues as a new chat")
        let kept = try XCTUnwrap(model.conversationArchive.conversation(first.id))
        XCTAssertEqual(kept.transcript, first.transcript, "the first chat's saved transcript is intact")
        XCTAssertEqual(kept.turns.map(\.question), ["First question"])
    }

    func testImportingSavedChatsKeepsANewerInMemoryCopy() throws {
        let directory = WorkspaceDirectory(url: try makeTemporaryVault(self))
        let (panel, model) = makePanel(answers: 0, directory: directory)
        let archive = model.conversationArchive
        let id = UUID()
        let start = Date()
        var saved = AssistantConversation(
            id: id, turns: [], transcript: [], provider: .anthropic, model: "model",
            contextFingerprint: "context", startedAt: start, archivedAt: start)
        saved.interruptedQuestion = "Older saved version"
        archive.save(saved)
        var filed = AssistantConversation(
            id: id, turns: [], transcript: [], provider: .anthropic, model: "model",
            contextFingerprint: "context", startedAt: start, archivedAt: start.addingTimeInterval(1))
        filed.interruptedQuestion = "Newer in-memory version"
        panel.aiPopup.file(filed)

        panel.fileSavedChats(from: model)

        XCTAssertEqual(archive.conversation(id)?.interruptedQuestion, "Older saved version")
        XCTAssertEqual(panel.aiPopup.chats.map(\.interruptedQuestion), ["Newer in-memory version"])
    }

    func testReopeningAChatThatDeleteAllRemovedSaysWhy() async throws {
        try XCTSkipIf(getuid() == 0, "root ignores folder permissions")
        let directory = WorkspaceDirectory(url: try makeTemporaryVault(self))
        let (panel, model) = makePanel(answers: 1, directory: directory)
        model.assistant.send("Old question")
        await model.assistant.waitForCompletion()
        panel.toggleAIPopup()
        let folder = directory.agentConversationsFolder
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        addTeardownBlock { [folder] in
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
        }
        XCTAssertFalse(model.conversationArchive.deleteAll(), "the read-only folder keeps the chat's file")
        let error = try XCTUnwrap(model.conversationArchive.deleteAllError)

        panel.aiPopup.section = .chats
        panel.aiPopup.chatIndex = 1
        XCTAssertTrue(panel.handleKey(keyCode: 36))
        XCTAssertEqual(panel.aiPopup.notice, error, "the chat does not just disappear")
        XCTAssertTrue(model.assistant.turns.isEmpty, "a deleted chat is never reopened")
    }
}

extension QuickPanelAIChatsTests {
    func testUnsavedOriginalRemainsReachableAfterCrossContextFollowUp() async throws {
        for changeVault in [false, true] {
            let directory = WorkspaceDirectory(url: try makeTemporaryVault(self))
            let (panel, model) = makePanel(answers: 3, directory: directory)
            let assistant = model.assistant
            // No disk fallback: covers disabled history and an original that could not be saved.
            assistant.onSave = nil
            assistant.send("Opening question")
            await assistant.waitForCompletion()
            let original = try XCTUnwrap(assistant.archivedConversation())
            XCTAssertTrue(panel.fileCurrentChat())
            if changeVault {
                assistant.startNewConversation(vaultAgents: nil, identity: "another-vault")
            } else {
                assistant.setModel("another-model")
            }
            panel.openAIChat(original.id)
            XCTAssertEqual(assistant.conversationID, original.id)
            XCTAssertEqual(assistant.conversationStartedAt, original.startedAt)
            XCTAssertEqual(assistant.turns, original.turns)
            XCTAssertEqual(assistant.archivedConversation()?.transcript, original.transcript)
            XCTAssertFalse(
                panel.aiPopup.chats.contains { $0.id == original.id }, "the open chat is not also an earlier row")
            // Filing and reopening alone must preserve the cross-context restore state.
            XCTAssertTrue(panel.fileCurrentChat())
            panel.openAIChat(original.id)
            assistant.send("Cross-context follow up")
            await assistant.waitForCompletion()
            let fork = try XCTUnwrap(assistant.archivedConversation())
            XCTAssertNotEqual(fork.id, original.id)
            XCTAssertGreaterThan(fork.startedAt, original.startedAt)
            XCTAssertEqual(fork.turns.first, original.turns.first)
            XCTAssertTrue(model.conversationArchive.conversations.isEmpty)
            XCTAssertEqual(
                panel.aiPopup.chats.first { $0.id == original.id }?.transcript, original.transcript,
                "the follow-up files the unchanged original")

            panel.stepAIChat(older: true)
            XCTAssertEqual(assistant.conversationID, original.id)
            panel.stepAIChat(older: false)
            XCTAssertEqual(assistant.conversationID, fork.id)
            assistant.send("Another follow up")
            await assistant.waitForCompletion()
            XCTAssertEqual(assistant.conversationStartedAt, fork.startedAt)
            XCTAssertTrue(panel.fileCurrentChat())
            panel.openAIChat(fork.id)
            panel.stepAIChat(older: true)
            XCTAssertEqual(assistant.conversationID, original.id)
            XCTAssertEqual(assistant.archivedConversation()?.transcript, original.transcript)
            panel.stepAIChat(older: false)
            XCTAssertEqual(assistant.conversationID, fork.id)
        }
    }

    func testDeletingAChatReopenedInAnotherContextKeepsItDeleted() async throws {
        let directory = WorkspaceDirectory(url: try makeTemporaryVault(self))
        let (panel, model) = makePanel(answers: 1, directory: directory)
        let assistant = model.assistant
        assistant.send("Opening question")
        await assistant.waitForCompletion()
        let original = try XCTUnwrap(assistant.archivedConversation())
        XCTAssertTrue(panel.fileCurrentChat())
        assistant.setModel("another-model")
        panel.openAIChat(original.id)
        XCTAssertEqual(assistant.conversationID, original.id)
        XCTAssertFalse(panel.aiPopup.chats.contains { $0.id == original.id }, "no deletable duplicate row")
        // Start a new chat, then delete the original from the list.
        XCTAssertTrue(panel.fileCurrentChat())
        let row = try XCTUnwrap(panel.aiPopup.chats.firstIndex { $0.id == original.id })
        panel.aiPopup.chatIndex = row + 1
        _ = panel.handleAIChatsKey(keyCode: 7, key: "x")
        XCTAssertFalse(panel.aiPopup.chats.contains { $0.id == original.id })
        XCTAssertTrue(panel.fileCurrentChat())
        XCTAssertFalse(panel.aiPopup.chats.contains { $0.id == original.id }, "a deleted chat stays deleted")
        XCTAssertFalse(model.conversationArchive.conversations.contains { $0.id == original.id })
    }

    func testClearingAChatReopenedInAnotherContextKeepsTheOriginalListed() async throws {
        let (panel, model) = makePanel(answers: 1)
        let assistant = model.assistant
        // No disk fallback: covers disabled history.
        assistant.onSave = nil
        assistant.send("Opening question")
        await assistant.waitForCompletion()
        let original = try XCTUnwrap(assistant.archivedConversation())
        XCTAssertTrue(panel.fileCurrentChat())
        assistant.setModel("another-model")
        panel.openAIChat(original.id)
        // New conversation from the main window, or a vault change, clears the session directly.
        assistant.clear()
        XCTAssertEqual(panel.aiPopup.chats.first { $0.id == original.id }?.transcript, original.transcript)
    }

    func testForkNavigationSurvivesArchiveReload() async throws {
        let directory = WorkspaceDirectory(url: try makeTemporaryVault(self))
        let (panel, model) = makePanel(answers: 2, directory: directory)
        let assistant = model.assistant
        assistant.send("Shared opening question")
        await assistant.waitForCompletion()
        let original = try XCTUnwrap(assistant.archivedConversation())
        XCTAssertTrue(panel.fileCurrentChat())
        assistant.setModel("another-model")
        panel.openAIChat(original.id)
        assistant.send("Follow up")
        await assistant.waitForCompletion()
        let fork = try XCTUnwrap(assistant.archivedConversation())
        XCTAssertNotEqual(fork.id, original.id)
        XCTAssertTrue(panel.fileCurrentChat())
        panel.aiPopup.chats.removeAll()
        await model.conversationArchive.load()
        panel.fileSavedChats(from: model)
        panel.openAIChat(fork.id)
        XCTAssertEqual(assistant.conversationStartedAt, fork.startedAt)
        panel.stepAIChat(older: true)
        XCTAssertEqual(assistant.conversationID, original.id)
        XCTAssertEqual(assistant.archivedConversation()?.transcript, original.transcript)
        panel.stepAIChat(older: false)
        XCTAssertEqual(assistant.conversationID, fork.id)
        XCTAssertEqual(assistant.conversationStartedAt, fork.startedAt)
    }

    func testEqualStartChatsUseTheSameTotalOrderInChatsAndNavigation() async throws {
        let (panel, model) = makePanel(answers: 1)
        let assistant = model.assistant
        assistant.send("Shared opening question")
        await assistant.waitForCompletion()
        let source = try XCTUnwrap(assistant.archivedConversation())
        assistant.leaveConversation()
        let ids = [UUID(), UUID(), UUID()].sorted { $0.uuidString < $1.uuidString }
        for id in ids {
            panel.aiPopup.file(
                AssistantConversation(
                    id: id, turns: source.turns, transcript: source.transcript, provider: source.provider,
                    model: source.model, contextFingerprint: source.contextFingerprint,
                    startedAt: source.startedAt, archivedAt: source.archivedAt))
        }
        XCTAssertEqual(panel.aiPopup.chats.map(\.id), Array(ids.reversed()))
        for id in ids.reversed() {
            panel.stepAIChat(older: true)
            XCTAssertEqual(assistant.conversationID, id)
        }
        panel.stepAIChat(older: true)
        XCTAssertEqual(assistant.conversationID, ids.first)
        for id in ids.dropFirst() {
            panel.stepAIChat(older: false)
            XCTAssertEqual(assistant.conversationID, id)
        }
        panel.stepAIChat(older: false)
        XCTAssertTrue(assistant.turns.isEmpty, "the newer end still opens a fresh chat")
        XCTAssertNil(assistant.conversationStartedAt)
    }

    func testRestoreAfterModelChangeShowsAnswersWithoutReplayingContext() async throws {
        let (_, model) = makePanel(answers: 1)
        model.assistant.send("Question")
        await model.assistant.waitForCompletion()
        let chat = try XCTUnwrap(model.assistant.archivedConversation())
        model.assistant.setModel("claude-other")
        XCTAssertFalse(model.assistant.restore(chat))
        XCTAssertEqual(model.assistant.turns.count, 1)
        XCTAssertTrue(model.assistant.transcript.isEmpty)
    }
}
