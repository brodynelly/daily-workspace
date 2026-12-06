import AppKit
import DailyCore
import XCTest

@testable import DailyWorkspace

/// The new-ticket popup text, and what an edit sends from its text.
extension QuickPanelBoardTicketTests {
    func testDelayedReadDoesNotPresentAfterLeavingOrRefilteringBoard() async throws {
        for key in ["e", "x"] {
            let work = SnapshotLuuna.workReader()
            work.set("tickets", Result<[LuunaTicketRecord], LuunaReadFailure>.success([]))
            let setup = await makePanel(work: work)
            let panel = setup.panel
            panel.currentRoute = .board
            press(panel, "ll")

            let gate = work.hold("showTicket")
            press(panel, key)
            try await gate.waitForArrival()
            if key == "e" {
                panel.navigate(to: .home)
            } else {
                panel.query = "Screen snapshot harness"
            }
            gate.open()
            await panel.board.work?.value
            XCTAssertTrue(setup.opened.documents.isEmpty, key)
            XCTAssertNil(panel.board.confirmation, key)
            XCTAssertTrue(setup.writer.calls.isEmpty, key)
        }
    }

    func testConfirmedWriteFinishesWithoutPresentingOnAnotherRoute() async throws {
        let setup = await makePanel()
        let panel = setup.panel
        panel.currentRoute = .board
        let gate = setup.writer.hold("close")
        defer { gate.open() }
        press(panel, "xy")
        try await gate.waitForArrival()
        panel.navigate(to: .home)
        gate.open()

        await panel.board.work?.value
        XCTAssertEqual(setup.writer.calls.map(\.command), ["close"])
        XCTAssertEqual(setup.writer.calls.first?.ticketID, "tkt_5d4c3b2a1f0e")
        XCTAssertNil(panel.toastMessage)
        XCTAssertNil(panel.board.notice)
    }

    func testCloseReplyForADifferentTicketIsNotConfirmed() async {
        let setup = await makePanel()
        let panel = setup.panel
        panel.currentRoute = .board
        setup.writer.script(
            "close", .success(FakeLuunaTicketWriter.ticket("tkt_wrong0000000", revision: 3, status: "closed")))
        press(panel, "xy")
        await panel.board.work?.value

        XCTAssertEqual(setup.writer.calls.first?.ticketID, "tkt_5d4c3b2a1f0e")
        XCTAssertNil(panel.toastMessage)
        XCTAssertTrue(panel.board.notice?.contains("Luuna did not confirm it") == true)
    }

    func testNewTicketTextSplitsAtTheLastCriteriaHeadingAndKeepsItemsAsTyped() throws {
        let text = QuickPanelTicketText.compose(intent: "Why\n\n- not a criterion", criteria: ["One", "Two"])
        XCTAssertEqual(text, "Why\n\n- not a criterion\n\n## Acceptance criteria\n\n- One\n- Two\n")
        XCTAssertEqual(
            QuickPanelTicketText(parsing: text),
            QuickPanelTicketText(intent: "Why\n\n- not a criterion", criteria: ["One", "Two"]))
        XCTAssertEqual(
            QuickPanelTicketText(
                parsing: "Intent\r\n### Acceptance Criteria:\r\n1. First\r\n* Second\n- [ ] Third\n-\n"),
            QuickPanelTicketText(intent: "Intent", criteria: ["First", "Second", "[ ] Third"]),
            "A checkbox stays as typed")
        XCTAssertNil(QuickPanelTicketText(parsing: "Only an intent").criteria)
        XCTAssertEqual(QuickPanelTicketText.compose(intent: "Only", criteria: []), "Only")
        for stray in ["- One\n\nplain after the list", "- One\n   wraps", "- One\n## Notes\n- Two"] {
            let parsed = QuickPanelTicketText(parsing: "Why\n\n## Acceptance criteria\n\n" + stray)
            XCTAssertTrue(parsed.hasStrayText, stray)
            XCTAssertEqual(parsed.criteria?.first, "One", "Nothing joins the item above: \(stray)")
        }
        let fields = try QuickPanelTicketDocuments.newTicketFields(
            "Why\n\n## Acceptance criteria\n\n- [x] Done\n", created: nil
        ).get()
        XCTAssertEqual(fields.intent, "Why")
        XCTAssertEqual(fields.criteria, ["[x] Done"])

        XCTAssertEqual(QuickPanelTicketDocuments.editIntent(" Why\n", loaded: "Old"), .success("Why"))
        XCTAssertEqual(
            QuickPanelTicketDocuments.editIntent("\n", loaded: "Old"),
            .failure(.invalidInput("Luuna cannot empty a ticket's intent.")))
        XCTAssertEqual(
            QuickPanelTicketDocuments.editIntent("", loaded: ""), .success(nil), "A ticket without one keeps none")
    }
}
