import DailyCore
import Foundation

/// The Gmail REST calls the app makes, with one access token: list the inbox's unread and starred messages, read
/// each one's subject (metadata only, never bodies), and change one message's labels. Nothing here sends mail.
struct GmailClient: Sendable {
    let token: String
    let session: URLSession

    static let base = "https://gmail.googleapis.com/gmail/v1/users/me"
    /// What the Mail screen lists from Gmail: unread messages in the inbox and starred messages anywhere.
    static let query = "(in:inbox is:unread) OR is:starred"
    static let maximumMessages = 50
    static let maximumConcurrentMetadataRequests = 5

    struct Message: Equatable, Sendable {
        let id: String
        let threadID: String
        let subject: String
        let labels: [String]
    }

    enum Failure: Error, Equatable {
        case unauthorized
        case http(Int)
        case malformed
    }

    /// Ids of the listed messages, newest first, and whether more were waiting past the cap.
    func listIDs() async throws -> (ids: [String], more: Bool) {
        var components = URLComponents(string: Self.base + "/messages")
        components?.queryItems = [
            URLQueryItem(name: "q", value: Self.query),
            URLQueryItem(name: "maxResults", value: "\(Self.maximumMessages)"),
        ]
        let object = try await json(components?.url)
        let ids = ((object["messages"] as? [[String: Any]]) ?? []).compactMap { $0["id"] as? String }
        return (ids, object["nextPageToken"] != nil)
    }

    /// The connected account's address, so web links open that mailbox and not the browser's first account.
    func emailAddress() async throws -> String {
        guard let address = try await json(URL(string: Self.base + "/profile"))["emailAddress"] as? String,
            !address.isEmpty
        else { throw Failure.unauthorized }
        return address
    }

    /// One message's subject and labels (metadata only).
    func message(_ id: String) async throws -> Message {
        var components = URLComponents(string: Self.base + "/messages/" + Self.pathSegment(id))
        components?.queryItems = [
            URLQueryItem(name: "format", value: "metadata"),
            URLQueryItem(name: "metadataHeaders", value: "Subject"),
        ]
        return try Self.parseMessage(try await json(components?.url))
    }

    /// Fetch metadata with a small rolling window, preserving the list order and failed slots.
    func messages(_ ids: [String]) async -> [Message?] {
        await Self.fetchMetadata(ids) { try await message($0) }
    }

    static func fetchMetadata(
        _ ids: [String], read: @escaping @Sendable (String) async throws -> Message
    ) async -> [Message?] {
        await withTaskGroup(of: (Int, Message?).self) { group in
            let initialCount = min(ids.count, maximumConcurrentMetadataRequests)
            for index in 0..<initialCount {
                let id = ids[index]
                _ = group.addTaskUnlessCancelled { (index, try? await read(id)) }
            }

            var results = [Message?](repeating: nil, count: ids.count)
            var next = initialCount
            for await (index, message) in group {
                results[index] = message
                if next < ids.count {
                    let index = next
                    let id = ids[index]
                    _ = group.addTaskUnlessCancelled { (index, try? await read(id)) }
                    next += 1
                }
            }
            return results
        }
    }

    /// Adds and removes labels on one message (`INBOX`, `UNREAD`, `STARRED`).
    func modify(_ id: String, add: [String], remove: [String]) async throws {
        guard let url = URL(string: Self.base + "/messages/" + Self.pathSegment(id) + "/modify") else {
            throw Failure.malformed
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["addLabelIds": add, "removeLabelIds": remove])
        _ = try await send(request)
    }

    // MARK: Parsing

    static func parseMessage(_ object: [String: Any]) throws -> Message {
        guard let id = object["id"] as? String, !id.isEmpty else { throw Failure.malformed }
        let headers = ((object["payload"] as? [String: Any])?["headers"] as? [[String: Any]]) ?? []
        let subject =
            headers.first { ($0["name"] as? String)?.caseInsensitiveCompare("Subject") == .orderedSame }?[
                "value"] as? String
        let trimmed = subject?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return Message(
            id: id, threadID: object["threadId"] as? String ?? id,
            subject: trimmed.isEmpty ? "(no subject)" : String(trimmed.prefix(512)),
            labels: object["labelIds"] as? [String] ?? [])
    }

    /// An id as one URL path segment (Gmail ids are hex, but never trust that).
    static func pathSegment(_ id: String) -> String {
        id.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
    }

    // MARK: Transport

    private func json(_ url: URL?) async throws -> [String: Any] {
        guard let url else { throw Failure.malformed }
        let data = try await send(URLRequest(url: url))
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw Failure.malformed
        }
        return object
    }

    private func send(_ request: URLRequest) async throws -> Data {
        var request = request
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401 { throw Failure.unauthorized }
        guard (200..<300).contains(status) else { throw Failure.http(status) }
        return data
    }
}

/// Gmail messages as open loops, in Gmail's own words: "Starred" (needs you) and "Unread".
enum GmailOpenLoopReader {
    static let starredStatus = "Starred"
    /// Starred and unread: both states stay known, so the Unread split keeps it and the Flagged split does too.
    static let starredUnreadStatus = "Starred, unread"
    static let cappedIssue = SourceIssue(
        message: "Gmail listed the newest \(GmailClient.maximumMessages) messages, so more may be waiting.")
    /// The same word Apple Mail's unread rows carry, so unread Gmail groups with unread Mail.
    static let unreadStatus = MailOpenLoopReader.unreadStatus

    static func loop(_ message: GmailClient.Message, observedAt: Date) -> OpenLoop? {
        let starred = message.labels.contains("STARRED")
        let unread = message.labels.contains("UNREAD")
        guard starred || unread else { return nil }
        return OpenLoop(
            authority: .gmail, nativeID: message.id, title: message.subject, kind: "message",
            nativeStatus: starred ? (unread ? starredUnreadStatus : starredStatus) : unreadStatus,
            isDoneInSource: false, observedAt: observedAt)
    }

    /// The labels each action adds and removes. Archive takes the message out of the inbox; nothing deletes.
    static func labelChange(_ action: MailMessageAction) -> (add: [String], remove: [String])? {
        switch action {
        case .archive: return ([], ["INBOX"])
        case .markRead: return ([], ["UNREAD"])
        case .markUnread: return (["UNREAD"], [])
        case .flag: return (["STARRED"], [])
        case .unflag: return ([], ["STARRED"])
        case .open, .reply: return nil
        }
    }

    /// The message in Gmail on the web, where Open and Reply take the person (replies are sent from there).
    /// `account` (the connected address) picks the mailbox through `authuser`; `/u/0/` would be whichever account
    /// the browser has first.
    static func webURL(messageID: String, account: String) -> URL? {
        var components = URLComponents(string: "https://mail.google.com/mail/")
        // Fully escaped, so a "+" in the address is not read as a space.
        components?.percentEncodedQuery = "authuser=" + GmailClient.pathSegment(account)
        components?.fragment = "all/" + GmailClient.pathSegment(messageID)
        return components?.url
    }
}
