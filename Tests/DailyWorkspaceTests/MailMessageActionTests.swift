import DailyCore
import XCTest

@testable import DailyWorkspace

final class MailMessageActionTests: XCTestCase {
    private func message(_ status: String, id: String = "abc@example.com") -> OpenLoop {
        OpenLoop(
            authority: .mail, nativeID: id, title: "Hello", kind: "message", nativeStatus: status,
            isDoneInSource: false, observedAt: Date())
    }

    func testKeysFollowMailStatus() {
        let unread = message(MailOpenLoopReader.unreadStatus)
        let flagged = message(MailOpenLoopReader.flaggedStatus)
        XCTAssertEqual(MailMessageAction.forKey("e", loop: unread), .archive)
        XCTAssertEqual(MailMessageAction.forKey("r", loop: unread), .reply)
        XCTAssertEqual(MailMessageAction.forKey("u", loop: unread), .markRead)
        XCTAssertEqual(MailMessageAction.forKey("U", loop: unread), .markUnread)
        XCTAssertEqual(MailMessageAction.forKey("s", loop: unread), .flag)
        XCTAssertEqual(MailMessageAction.forKey("s", loop: flagged), .unflag)
        XCTAssertNil(MailMessageAction.forKey("x", loop: unread))
        XCTAssertEqual(MailMessageAction.markRead.key, "u")
        XCTAssertEqual(MailMessageAction.markUnread.key, "⇧U")
    }

    func testOnlyMailRowsOfferMailActions() {
        let task = OpenLoop(
            authority: .local, nativeID: UUID().uuidString, title: "Task", kind: "task", nativeStatus: "TODO",
            isDoneInSource: false, observedAt: Date())
        XCTAssertNil(MailMessageAction.forKey("e", loop: task))
        XCTAssertEqual(MailMessageAction.offered(for: task), [])
        XCTAssertTrue(MailMessageAction.offered(for: message(MailOpenLoopReader.flaggedStatus)).contains(.unflag))
        XCTAssertFalse(MailMessageAction.offered(for: message(MailOpenLoopReader.unreadStatus)).contains(.markUnread))
    }

    func testMessageIDAndLink() {
        let loop = message("Unread", id: "<a+b/c@example.com>")
        XCTAssertEqual(MailMessageAction.messageID(of: loop), "<a+b/c@example.com>")
        XCTAssertEqual(
            MailMessageAction.messageURL(for: "<a+b/c@example.com>")?.absoluteString,
            "message://%3Ca%2Bb%2Fc%40example%2Ecom%3E")
        XCTAssertNil(MailMessageAction.messageURL(for: "<>"))
    }

    func testReplyNeverSends() {
        XCTAssertEqual(MailMessageRunner.handlerCall(.reply).handler, "replymessage")
        XCTAssertTrue(MailMessageAction.reply.doneWords.contains("Send it from there"))
    }
}
