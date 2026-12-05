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

    func testSplitInboxAndSearchKeepMatchingMail() {
        let unread = message(MailOpenLoopReader.unreadStatus, id: "one@example.com")
        let flagged = OpenLoop(
            authority: .gmail, nativeID: "g1", title: "Café invoice", kind: "message",
            nativeStatus: GmailOpenLoopReader.starredStatus, isDoneInSource: false, observedAt: Date())
        var filter = OpenLoopsFilter()
        filter.mailSplit = .unread
        XCTAssertEqual(filter.apply(to: [unread, flagged]).map(\.id), [unread.id])
        filter.mailSplit = .flagged
        XCTAssertEqual(filter.apply(to: [unread, flagged]).map(\.id), [flagged.id])
        filter.mailSplit = .all
        filter.query = "cafe INV"
        XCTAssertEqual(filter.apply(to: [unread, flagged]).map(\.id), [flagged.id])
        XCTAssertTrue(filter.isDefault, "The split and search show in their own bar, not the filter line")
        let counts = MailTriageBar.counts(of: [unread, flagged])
        XCTAssertEqual(counts[.unread], 1)
        XCTAssertEqual(counts[.flagged], 1)
        XCTAssertEqual(counts[.all], 2)

        let both = OpenLoop(
            authority: .gmail, nativeID: "g2", title: "Both", kind: "message",
            nativeStatus: GmailOpenLoopReader.starredUnreadStatus, isDoneInSource: false, observedAt: Date())
        XCTAssertTrue(MailSplit.unread.keeps(both))
        XCTAssertTrue(MailSplit.flagged.keeps(both))
        XCTAssertEqual(MailMessageAction.offered(for: both), [.open, .reply, .archive, .markRead, .unflag])
    }
}
