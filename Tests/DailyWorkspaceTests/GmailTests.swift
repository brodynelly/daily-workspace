import DailyCore
import XCTest

@testable import DailyWorkspace

final class GmailTests: XCTestCase {
    func testPKCEChallengeIsS256Base64URL() {
        XCTAssertEqual(
            GmailOAuth.challenge(for: "dBjftJeZ4CVP-mJ92K9VsBgL1E0fZkh1j8LnW5i4Esw"),
            "jaiOvU5uVs_KHY4D_o8xkhmhWYRz6OMrg5qFUfUOoxA")
        let verifier = GmailOAuth.makeVerifier()
        XCTAssertEqual(verifier.count, 43)
        XCTAssertFalse(verifier.contains("=") || verifier.contains("+") || verifier.contains("/"))
    }

    func testRedirectCodeIsCheckedAgainstState() {
        let request = "GET /?state=abc&code=4%2F0Ab&scope=x HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n"
        XCTAssertEqual(try GmailOAuth.code(fromRequest: request, state: "abc").get(), "4/0Ab")
        XCTAssertEqual(GmailOAuth.code(fromRequest: request, state: "other"), .failure(.stateMismatch))
        XCTAssertEqual(
            GmailOAuth.code(fromRequest: "GET /?error=access_denied&state=abc HTTP/1.1", state: "abc"),
            .failure(.denied("access_denied")))
    }

    func testAuthorizationURLAsksForModifyScopeWithPKCE() throws {
        let url = try XCTUnwrap(
            GmailOAuth.authorizationURL(clientID: "id", redirect: "http://127.0.0.1:5000", challenge: "c", state: "s"))
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let query = Dictionary(items.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { first, _ in first })
        XCTAssertEqual(query["scope"], GmailOAuth.scope)
        XCTAssertEqual(query["code_challenge_method"], "S256")
        XCTAssertEqual(query["redirect_uri"], "http://127.0.0.1:5000")
        XCTAssertEqual(query["access_type"], "offline")
    }

    func testTokenParsingKeepsRefreshAndFailsClosed() throws {
        let now = Date(timeIntervalSince1970: 0)
        let body = Data(#"{"access_token":"a","refresh_token":"r","expires_in":3600}"#.utf8)
        let tokens = try GmailOAuth.parseTokens(body, status: 200, now: now)
        XCTAssertEqual(tokens.access, "a")
        XCTAssertEqual(tokens.refresh, "r")
        XCTAssertEqual(tokens.expires, now.addingTimeInterval(3540))
        XCTAssertThrowsError(
            try GmailOAuth.parseTokens(Data(#"{"error":"invalid_grant"}"#.utf8), status: 400, now: now))
    }

    func testMessagesBecomeLoopsInGmailsWords() throws {
        let object: [String: Any] = [
            "id": "18c", "threadId": "18a", "labelIds": ["INBOX", "UNREAD", "STARRED"],
            "payload": ["headers": [["name": "Subject", "value": "  Lunch?  "]]],
        ]
        let message = try GmailClient.parseMessage(object)
        XCTAssertEqual(message.subject, "Lunch?")
        let loop = try XCTUnwrap(GmailOpenLoopReader.loop(message, observedAt: Date()))
        XCTAssertEqual(loop.authority, .gmail)
        XCTAssertEqual(loop.nativeStatus, GmailOpenLoopReader.starredUnreadStatus)
        XCTAssertEqual(MailMessageAction.messageID(of: loop), "18c")
        XCTAssertEqual(MailMessageAction.forKey("s", loop: loop), .unflag)
        XCTAssertTrue(OpenLoopsStore.needsYou(loop))
        XCTAssertTrue(LoopAuthority.gmail.isMail)
    }

    func testActionsOnlyChangeLabelsAndNeverDelete() {
        XCTAssertEqual(GmailOpenLoopReader.labelChange(.archive)?.remove, ["INBOX"])
        XCTAssertEqual(GmailOpenLoopReader.labelChange(.markRead)?.remove, ["UNREAD"])
        XCTAssertEqual(GmailOpenLoopReader.labelChange(.flag)?.add, ["STARRED"])
        XCTAssertNil(GmailOpenLoopReader.labelChange(.reply))
    }

    func testWebLinksOpenTheConnectedAccount() {
        let url = GmailOpenLoopReader.webURL(messageID: "18c2abc", account: "me+work@example.com")
        XCTAssertEqual(url?.host, "mail.google.com")
        let items = url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems }
        XCTAssertEqual(items?.first { $0.name == "authuser" }?.value, "me+work@example.com")
        XCTAssertEqual(url?.fragment, "all/18c2abc")
    }

    func testMetadataReadsAreParallelBoundedAndKeepOrderAndFailures() async {
        let read = MetadataReads()
        let ids = (0..<12).map(String.init)
        let messages = await GmailClient.fetchMetadata(ids) { try await read.message($0) }
        let peak = await read.peak

        XCTAssertGreaterThan(peak, 1)
        XCTAssertLessThanOrEqual(peak, GmailClient.maximumConcurrentMetadataRequests)
        XCTAssertEqual(messages.map { $0?.id }, ids.map { $0 == "3" ? nil : $0 })
    }
}

private actor MetadataReads {
    private var active = 0
    private(set) var peak = 0

    func message(_ id: String) async throws -> GmailClient.Message {
        active += 1
        peak = max(peak, active)
        defer { active -= 1 }
        try await Task.sleep(for: .milliseconds(10))
        if id == "3" { throw GmailClient.Failure.http(503) }
        return GmailClient.Message(id: id, threadID: id, subject: id, labels: [])
    }
}
