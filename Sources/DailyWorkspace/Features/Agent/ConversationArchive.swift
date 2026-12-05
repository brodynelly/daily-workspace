import CryptoKit
import DailyCore
import Foundation

/// Saved Assistant conversations, one file per conversation under `~/.config/daily-workspace/agent/conversations`,
/// each sealed with AES-GCM under a 256-bit key kept in the login Keychain (never on disk). Transcripts are kept
/// byte-for-byte, so a resumed conversation replays its thinking blocks unchanged.
///
/// Off when Settings → AI → Agent → Save conversations is off: nothing is written, and turning it off does not
/// delete what is saved (Delete all history does). Files older than the retention period are deleted at launch.
@MainActor
final class ConversationArchive: ObservableObject {
    /// Saved conversations, newest first.
    @Published private(set) var conversations: [AssistantConversation] = []
    /// Files that could not be opened (a lost key or a damaged file); they are left in place.
    @Published private(set) var unreadable = 0
    /// The last save or single delete that failed; cleared by the next one that succeeds.
    @Published private(set) var storageError: String?
    /// What the last Delete all history left on this Mac (files or the key). It stays until a Delete all history
    /// succeeds, whatever else is saved or deleted meanwhile.
    @Published private(set) var deleteAllError: String?
    /// When Delete all history last ran. Conversations archived before it are gone, including copies other views
    /// hold in memory, which must drop them rather than reopen and save them again.
    private(set) var clearedAt: Date?
    /// Called after Delete all history, to clear the open conversation too.
    var onDeleteAll: (() -> Void)?

    private let folder: URL
    private let keyStore: APIKeyStore
    private let isEnabled: () -> Bool
    private let retentionDays: () -> Int
    private let now: () -> Date
    private var cipher: ConversationCipher?

    nonisolated static let keyService = "app.dailyworkspace.agent-history"
    nonisolated static let fileExtension = "chat"

    init(
        folder: URL, keyStore: APIKeyStore, isEnabled: @escaping () -> Bool,
        retentionDays: @escaping () -> Int = { 180 }, now: @escaping () -> Date = { Date() }
    ) {
        self.folder = folder
        self.keyStore = keyStore
        self.isEnabled = isEnabled
        self.retentionDays = retentionDays
        self.now = now
    }

    /// Read every saved conversation, deleting those past retention. The Keychain read and decryption run off the
    /// main actor, so a stalled security daemon can't block startup; conversations saved meanwhile are kept.
    func load() async {
        let folder = folder
        let keyStore = keyStore
        let known = cipher
        let cleared = clearedAt
        let cutoff = now().addingTimeInterval(-Double(retentionDays()) * 86_400)
        let result = await Task.detached(priority: .utility) {
            Self.read(folder: folder, keyStore: keyStore, cipher: known, cutoff: cutoff)
        }.value
        // Delete all history during the read removed the key; a cipher read before it must not come back.
        guard clearedAt == cleared else { return }
        if cipher == nil { cipher = result.cipher }
        unreadable = result.failed
        let saved = Set(conversations.map(\.id))
        let loaded = result.conversations.filter { !saved.contains($0.id) && !wasDeleted($0) }
        conversations = (conversations + loaded).sorted { $0.archivedAt > $1.archivedAt }
    }

    private struct ReadResult: Sendable {
        var cipher: ConversationCipher?
        var conversations: [AssistantConversation] = []
        var failed = 0
    }

    private nonisolated static func read(
        folder: URL, keyStore: APIKeyStore, cipher known: ConversationCipher?, cutoff: Date
    ) -> ReadResult {
        var result = ReadResult(cipher: known)
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return result }
        for name in names where name.hasSuffix("." + fileExtension) {
            let url = folder.appendingPathComponent(name)
            do {
                guard let sealed = try PrivateFile.read(url) else { continue }
                let cipher = try result.cipher ?? ConversationCipher(keyStore: keyStore, create: false)
                result.cipher = cipher
                let data = try cipher.open(sealed)
                let conversation = try PrivateFile.decoder().decode(StoredConversation.self, from: data).conversation
                if conversation.archivedAt < cutoff {
                    try? FileManager.default.removeItem(at: url)
                } else {
                    result.conversations.append(conversation)
                }
            } catch {
                result.failed += 1
            }
        }
        return result
    }

    /// Save `conversation`, replacing its earlier version. One with no turns and nothing running is removed.
    func save(_ conversation: AssistantConversation) {
        guard isEnabled(), !wasDeleted(conversation) else { return }
        conversations.removeAll { $0.id == conversation.id }
        guard !conversation.turns.isEmpty || conversation.interruptedQuestion != nil else {
            try? FileManager.default.removeItem(at: url(for: conversation.id))
            return
        }
        do {
            let data = try PrivateFile.encoder().encode(StoredConversation(conversation))
            try PrivateFile.write(try cipherForUse(create: true).seal(data), to: url(for: conversation.id))
            conversations.insert(conversation, at: 0)
            storageError = nil
        } catch {
            Log.assistant.error("A conversation could not be saved: \(Log.code(error), privacy: .public)")
            storageError = "Chat history could not be saved."
        }
    }

    /// True for a conversation that Delete all history removed (it started before the deletion).
    func wasDeleted(_ conversation: AssistantConversation) -> Bool {
        guard let clearedAt else { return false }
        return conversation.startedAt <= clearedAt
    }

    func conversation(_ id: UUID) -> AssistantConversation? {
        conversations.first { $0.id == id }
    }

    /// Delete one saved conversation. Its row goes only once its file is gone (a missing file counts as gone);
    /// otherwise the row stays and `storageError` says so, so Delete can be tried again. Returns whether it is gone.
    @discardableResult
    func delete(_ id: UUID) -> Bool {
        guard Self.remove(url(for: id)) else {
            Log.assistant.error("A saved conversation could not be deleted")
            storageError = "A saved chat could not be deleted, so it is still on this Mac. Try deleting it again."
            return false
        }
        conversations.removeAll { $0.id == id }
        storageError = nil
        return true
    }

    /// Delete every saved conversation and the key that sealed them. Conversations started before now count as
    /// deleted at once (`wasDeleted`), but a row goes only once its file is gone: files or a key that could not be
    /// removed stay listed and are reported in `deleteAllError`, so Delete all history can be tried again. Returns
    /// whether everything is gone.
    @discardableResult
    func deleteAll() -> Bool {
        var names: Set<String> = []
        var listed = true
        do {
            names = Set(
                try FileManager.default.contentsOfDirectory(atPath: folder.path)
                    .filter { $0.hasSuffix("." + Self.fileExtension) })
        } catch {
            listed = Self.isMissing(error)
        }
        // Listed chats are deleted by name too, so a folder that can't be listed still loses what it can.
        names.formUnion(conversations.map { url(for: $0.id).lastPathComponent })
        let left = names.sorted().filter { !Self.remove(folder.appendingPathComponent($0)) }
        var keyRemoved = true
        do {
            try keyStore.save("")
        } catch {
            keyRemoved = false
        }
        let leftIDs = Set(left.compactMap { UUID(uuidString: String($0.dropLast(Self.fileExtension.count + 1))) })
        cipher = nil
        conversations = conversations.filter { leftIDs.contains($0.id) }
        unreadable = left.count - conversations.count
        clearedAt = now()
        let complete = listed && left.isEmpty && keyRemoved
        if complete {
            storageError = nil
            deleteAllError = nil
        } else {
            Log.assistant.error(
                "Delete all left \(left.count, privacy: .public) files, key kept \(!keyRemoved, privacy: .public)")
            deleteAllError = Self.deleteAllFailure(files: left.count, keyLeft: !keyRemoved, listed: listed)
        }
        onDeleteAll?()
        return complete
    }

    /// What Delete all history could not delete, and that it can be tried again.
    private static func deleteAllFailure(files: Int, keyLeft: Bool, listed: Bool) -> String {
        var reasons: [String] = []
        if !listed {
            reasons.append("The chat history folder could not be read, so some chats may still be on this Mac.")
        }
        if files == 1 { reasons.append("1 saved chat could not be deleted.") }
        if files > 1 { reasons.append("\(files) saved chats could not be deleted.") }
        if keyLeft { reasons.append("The history key could not be removed from the Keychain.") }
        return (reasons + ["Choose Delete all history to try again."]).joined(separator: " ")
    }

    /// Remove the file at `url`. True when it is gone afterwards; a file that was already missing counts as gone.
    private nonisolated static func remove(_ url: URL) -> Bool {
        do {
            try FileManager.default.removeItem(at: url)
            return true
        } catch {
            return isMissing(error)
        }
    }

    private nonisolated static func isMissing(_ error: Error) -> Bool {
        let error = error as NSError
        if error.domain == NSPOSIXErrorDomain { return error.code == Int(ENOENT) }
        return error.domain == NSCocoaErrorDomain
            && [NSFileNoSuchFileError, NSFileReadNoSuchFileError].contains(error.code)
    }

    private func url(for id: UUID) -> URL {
        folder.appendingPathComponent("\(id.uuidString).\(Self.fileExtension)")
    }

    private func cipherForUse(create: Bool) throws -> ConversationCipher {
        if let cipher { return cipher }
        let made = try ConversationCipher(keyStore: keyStore, create: create)
        cipher = made
        return made
    }
}

/// AES-GCM sealing with a random 256-bit key stored (base64) in the Keychain.
struct ConversationCipher {
    let key: SymmetricKey

    struct MissingKey: Error {}

    init(key: SymmetricKey) {
        self.key = key
    }

    /// The saved key, or a new one saved now when `create` is true.
    init(keyStore: APIKeyStore, create: Bool) throws {
        if let saved = try keyStore.read(), let data = Data(base64Encoded: saved), data.count == 32 {
            key = SymmetricKey(data: data)
            return
        }
        guard create else { throw MissingKey() }
        let fresh = SymmetricKey(size: .bits256)
        try keyStore.save(fresh.withUnsafeBytes { Data($0) }.base64EncodedString())
        key = fresh
    }

    func seal(_ data: Data) throws -> Data {
        guard let combined = try AES.GCM.seal(data, using: key).combined else { throw CryptoKitError.incorrectKeySize }
        return combined
    }

    func open(_ data: Data) throws -> Data {
        try AES.GCM.open(AES.GCM.SealedBox(combined: data), using: key)
    }
}

/// The on-disk shape of a conversation. Content blocks are stored as their exact bytes.
private struct StoredConversation: Codable {
    struct Message: Codable {
        let role: String
        let content: [Data]
    }

    struct Citation: Codable {
        let kind: String
        let value: String

        var citation: ToolCitation? {
            ToolCitation.Kind(rawValue: kind).map { ToolCitation(kind: $0, value: value) }
        }
    }

    struct ToolCall: Codable {
        let id: String
        let name: String
        let arguments: String
        let isError: Bool
        let errorMessage: String?
        let citations: [Citation]
    }

    struct Usage: Codable {
        let input: Int
        let output: Int
        let cacheWrite: Int
        let cacheRead: Int
    }

    struct Turn: Codable {
        let id: UUID
        let question: String
        let answer: String
        let finalAnswer: String
        let toolCalls: [ToolCall]
        let askedAt: Date
        let fallbackModel: String?
        let usage: Usage
        let contextTokens: Int
    }

    var version = 1
    let id: UUID
    let provider: AssistantProvider
    let model: String
    let contextFingerprint: String
    let startedAt: Date
    let archivedAt: Date
    let origin: String
    let interruptedQuestion: String?
    let messages: [Message]
    let turns: [Turn]

    init(_ conversation: AssistantConversation) {
        id = conversation.id
        provider = conversation.provider
        model = conversation.model
        contextFingerprint = conversation.contextFingerprint
        startedAt = conversation.startedAt
        archivedAt = conversation.archivedAt
        origin = conversation.origin
        interruptedQuestion = conversation.interruptedQuestion
        messages = conversation.transcript.map { Message(role: $0.role.rawValue, content: $0.content) }
        turns = conversation.turns.map { turn in
            Turn(
                id: turn.id, question: turn.question, answer: turn.answer, finalAnswer: turn.finalAnswer,
                toolCalls: turn.toolCalls.map { call in
                    ToolCall(
                        id: call.id, name: call.name, arguments: call.arguments, isError: call.isError,
                        errorMessage: call.errorMessage,
                        citations: call.citations.map { Citation(kind: $0.kind.rawValue, value: $0.value) })
                },
                askedAt: turn.askedAt, fallbackModel: turn.fallbackModel,
                usage: Usage(
                    input: turn.usage.inputTokens, output: turn.usage.outputTokens,
                    cacheWrite: turn.usage.cacheCreationInputTokens, cacheRead: turn.usage.cacheReadInputTokens),
                contextTokens: turn.contextTokens)
        }
    }

    var conversation: AssistantConversation {
        let transcript = messages.compactMap { message in
            AgentMessage.Role(rawValue: message.role).map { AgentMessage(role: $0, content: message.content) }
        }
        let turns = self.turns.map { turn in
            var made = AssistantTurn(
                id: turn.id, question: turn.question, answer: turn.answer, finalAnswer: turn.finalAnswer,
                toolCalls: turn.toolCalls.map { call in
                    AssistantToolCall(
                        id: call.id, name: call.name, arguments: call.arguments, isError: call.isError,
                        errorMessage: call.errorMessage,
                        citations: call.citations.compactMap(\.citation))
                },
                askedAt: turn.askedAt, fallbackModel: turn.fallbackModel)
            made.usage = AgentUsage(
                inputTokens: turn.usage.input, outputTokens: turn.usage.output,
                cacheCreationInputTokens: turn.usage.cacheWrite, cacheReadInputTokens: turn.usage.cacheRead)
            made.contextTokens = turn.contextTokens
            return made
        }
        var conversation = AssistantConversation(
            id: id, turns: turns, transcript: transcript, provider: provider, model: model,
            contextFingerprint: contextFingerprint, startedAt: startedAt, archivedAt: archivedAt)
        conversation.origin = origin
        conversation.interruptedQuestion = interruptedQuestion
        return conversation
    }
}
