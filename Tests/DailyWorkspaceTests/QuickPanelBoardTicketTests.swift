import AppKit
import DailyCore
import XCTest

@testable import DailyWorkspace

/// Board ticket changes (approved 2026-12-05): n, e, x and o through a fake writer; no test reaches a real `lu`.
@MainActor
final class QuickPanelBoardTicketTests: XCTestCase {
    /// The popup documents the Board opened; the popup itself is never shown in tests.
    private final class Opened {
        var documents: [QuickPanelNoteDocument] = []
    }

    private struct Panel {
        let panel: QuickPanelController
        let model: AppModel
        let writer: FakeLuunaTicketWriter
        let opened: Opened
    }

    private func makePanel(work: FakeLuunaWorkReader = SnapshotLuuna.workReader(), writable: Bool = true) async
        -> Panel
    {
        let keys = FakeKeyStore()
        keys.fake(LuunaSettings.account(for: .standard)).key = "fixture-token"
        let model = AppModel(
            dependencies: .test(luunaReader: SnapshotLuuna.reader(), luunaWorkReader: work, luunaKeys: keys))
        await model.luuna.refresh()
        model.projects.selectLuuna(LuunaProjectBinding(origin: model.luuna.origin, projectID: "daily-workspace"))
        await model.luunaWork.refresh()
        let panel = QuickPanelController()
        panel.model = model
        let writer = FakeLuunaTicketWriter()
        if writable { model.luunaWork.ticketWriter = writer }
        let opened = Opened()
        panel.board.present = { opened.documents.append($0) }
        return Panel(panel: panel, model: model, writer: writer, opened: opened)
    }

    private func press(_ panel: QuickPanelController, _ keys: String) {
        for key in keys { XCTAssertTrue(panel.handleKey(keyCode: 0, characters: String(key)), "\(key)") }
    }

    private func hints(_ panel: QuickPanelController) -> [String] {
        (panel.boardHints ?? []).map { "\($0.0) \($0.1)" }
    }

    private func boardReads(_ work: FakeLuunaWorkReader) -> Int { work.calls.filter { $0.name == "board" }.count }

    private static let closedDetail = """
        {"id":"tkt_7f3a91c2e4b5","project_id":"daily-workspace","revision":3,"title":"Screen snapshot harness",
         "status":"closed","intent":"Render every screen.","acceptance_criteria":["Light and dark"]}
        """

    /// Each hint names what its key does now (mx-9666cd): ticket keys only while the Board can write.
    func testBoardHintsNameWhatEachTicketKeyDoes() async throws {
        let panel = await makePanel().panel
        press(panel, "b")
        XCTAssertEqual(
            hints(panel),
            [
                "h/l Lanes", "j/k Cards", "↵ Ticket", "n New ticket", "e Edit ticket", "x Close ticket", "[ ] Project",
                "r Refresh", "q Hide",
            ])
        press(panel, "x")
        XCTAssertEqual(hints(panel), ["y Close ticket", "n/esc Cancel"])
        XCTAssertTrue(panel.handleKey(keyCode: 53))
        XCTAssertTrue(panel.handleKey(keyCode: 36))
        XCTAssertEqual(
            hints(panel), ["n New ticket", "e Edit ticket", "x Close ticket", "↵/h/esc Close detail", "q Hide"])

        let readOnly = await makePanel(writable: false).panel
        press(readOnly, "b")
        XCTAssertEqual(hints(readOnly), ["h/l Lanes", "j/k Cards", "↵ Ticket", "[ ] Project", "r Refresh", "q Hide"])
    }

    func testNewTicketCreatesOnceWithOneKeyThenEditsAndReadsTheBoardAgain() async throws {
        let work = SnapshotLuuna.workReader()
        let setup = await makePanel(work: work)
        let panel = setup.panel
        let writer = setup.writer
        let opened = setup.opened
        panel.currentRoute = .board
        press(panel, "n")
        XCTAssertEqual(panel.currentRoute, .board, "n on the Board is a new ticket, not the Daily screen")
        let document = try XCTUnwrap(opened.documents.last)
        XCTAssertEqual(document.kind, .ticket)
        XCTAssertTrue(document.titleIsEditable)
        XCTAssertEqual(document.titlePlaceholder, "Ticket title")
        XCTAssertEqual(document.location, "New ticket in Daily Workspace")
        XCTAssertTrue(document.isNew)

        await document.save()
        XCTAssertEqual(document.phase, .failed("A ticket needs a title."))
        document.title = "Ticket keys"
        document.text = "Why it matters\n\n## Acceptance criteria\n\n- "
        await document.save()
        XCTAssertEqual(document.phase, .failed("Add at least one acceptance criterion under ## Acceptance criteria."))
        XCTAssertTrue(writer.calls.isEmpty, "Nothing reaches lu before the ticket is complete")

        document.text = "Why it matters\n\n## Acceptance criteria\n\n- It works\n\nand more about why\n"
        await document.save()
        XCTAssertEqual(
            document.phase, .failed("Only list items belong under ## Acceptance criteria; move other text above it."))
        XCTAssertTrue(writer.calls.isEmpty, "Text after the list is never appended to a criterion")

        writer.script(
            "create", .failure(.unavailable(.timedOut)), .failure(.alreadyCreated),
            .success(FakeLuunaTicketWriter.ticket("tkt_new000000001", revision: 1, title: "Ticket keys")))
        document.text = "Why it matters\n\n## Acceptance criteria\n\n- It works\n"
        let reads = boardReads(work)
        await document.save()
        XCTAssertEqual(document.phase, .failed("Luuna did not answer in time; refresh to see whether it changed"))
        XCTAssertTrue(document.isNew)
        document.text = "Why it matters a lot\n\n## Acceptance criteria\n\n- It works\n"
        let retryReads = boardReads(work)
        await document.save()
        XCTAssertEqual(
            document.phase,
            .failed(
                "Luuna already created this ticket from an earlier save. It is on the board (r refreshes it); "
                    + "edit it there with e"))
        XCTAssertGreaterThan(boardReads(work), retryReads, "The board is read again so the ticket shows")
        XCTAssertTrue(document.isNew)
        document.text = "Why it matters\n\n## Acceptance criteria\n\n- It works\n"
        await document.save()
        guard case .saved = document.phase else { return XCTFail("Expected saved, got \(document.phase)") }
        XCTAssertFalse(document.isNew)
        XCTAssertEqual(document.location, "tkt_new000000001 · revision 1")
        let creates = writer.calls.filter { $0.command == "create" }
        XCTAssertEqual(creates.count, 3)
        XCTAssertEqual(Set(creates.compactMap(\.key)).count, 1, "Every retry sends the document's one key")
        XCTAssertEqual(creates.last?.projectID, "daily-workspace")
        XCTAssertEqual(
            creates.last?.draft,
            LuunaTicketDraft(title: "Ticket keys", intent: "Why it matters", criteria: ["It works"]))
        XCTAssertGreaterThan(boardReads(work), reads, "The board is read again from the runtime")

        document.title = "Ticket keys on the Board"
        await document.save()
        XCTAssertEqual(writer.calls.last?.command, "edit")
        XCTAssertEqual(writer.calls.last?.ticketID, "tkt_new000000001")
        XCTAssertEqual(writer.calls.last?.revision, 1)
        XCTAssertEqual(
            writer.calls.last?.edit, LuunaTicketEdit(title: "Ticket keys on the Board", intent: "Why it matters"))
        XCTAssertEqual(document.location, "tkt_new000000001 · revision 2")
        let calls = writer.calls.count
        document.text += "- Also this\n"
        await document.save()
        XCTAssertEqual(
            document.phase,
            .failed(
                "Acceptance criteria stay as created; change only the title and the text above ## Acceptance criteria."
            ))
        XCTAssertEqual(writer.calls.count, calls, "Criteria are never edited from the app")
    }

    /// e opens the title and intent only (the criteria stay read-only in the detail); a save sends them and never
    /// `--criterion`, even when the text holds a criteria list.
    func testEditOpensTheIntentAsReadAndNeverSendsCriteria() async throws {
        let work = SnapshotLuuna.workReader()
        let setup = await makePanel(work: work)
        let panel = setup.panel
        let writer = setup.writer
        panel.currentRoute = .board
        press(panel, "lle")
        await panel.board.work?.value
        XCTAssertEqual(work.calls.last?.name, "showTicket")
        XCTAssertEqual(work.calls.last?.projectID, "tkt_7f3a91c2e4b5")
        let document = try XCTUnwrap(setup.opened.documents.last)
        XCTAssertEqual(document.title, "Screen snapshot harness")
        XCTAssertEqual(document.location, "tkt_7f3a91c2e4b5 · revision 3")
        XCTAssertFalse(document.isNew)
        let intent = "Render every screen in light and dark so design changes are reviewed from images."
        XCTAssertEqual(document.text, intent)

        document.title = "Screen snapshot harness v2"
        await document.save()
        XCTAssertEqual(writer.calls.last?.revision, 3)
        XCTAssertEqual(writer.calls.last?.edit, LuunaTicketEdit(title: "Screen snapshot harness v2", intent: intent))
        XCTAssertEqual(document.location, "tkt_7f3a91c2e4b5 · revision 4")

        let typed = intent + "\n\n## Acceptance criteria\n\n- Runs in CI"
        document.text = typed + "\n"
        await document.save()
        XCTAssertEqual(writer.calls.last?.revision, 4)
        XCTAssertEqual(writer.calls.last?.edit?.intent, typed, "A typed list is part of the intent, not a criterion")
        XCTAssertNil(writer.calls.last?.draft)

        writer.script("edit", .failure(.conflict))
        document.title = "Changed elsewhere"
        await document.save()
        XCTAssertEqual(document.phase, .conflict("Changed in Luuna since you opened it"))
        XCTAssertEqual(document.location, "tkt_7f3a91c2e4b5 · revision 5", "A conflict changes nothing")

        let calls = writer.calls.count
        document.text = " \n"
        await document.save()
        XCTAssertEqual(document.phase, .failed("Luuna cannot empty a ticket's intent."))
        XCTAssertEqual(writer.calls.count, calls, "No process starts for an emptied intent")
    }

    func testCloseAsksFirstThenRunsAtTheRevisionTheBoardRead() async throws {
        let work = SnapshotLuuna.workReader()
        let setup = await makePanel(work: work)
        let panel = setup.panel
        let writer = setup.writer
        panel.currentRoute = .board
        press(panel, "x")
        XCTAssertEqual(panel.board.confirmation?.prompt, "Close tkt_5d4c3b2a1f0e? y to confirm, esc to cancel")
        XCTAssertTrue(panel.handleKey(keyCode: 53))
        XCTAssertNil(panel.board.confirmation)
        XCTAssertEqual(panel.currentRoute, .board, "Esc cancels the question, not the Board")
        press(panel, "xn")
        XCTAssertNil(panel.board.confirmation)
        XCTAssertTrue(writer.calls.isEmpty)

        let reads = boardReads(work)
        press(panel, "xy")
        await panel.board.work?.value
        XCTAssertEqual(writer.calls.map(\.command), ["close"])
        XCTAssertEqual(writer.calls.first?.ticketID, "tkt_5d4c3b2a1f0e")
        XCTAssertEqual(writer.calls.first?.revision, 2, "The tickets list's revision for a card without one")
        XCTAssertNil(writer.calls.first?.reason)
        XCTAssertEqual(panel.toastMessage, "Closed tkt_5d4c3b2a1f0e (revision 3)")
        XCTAssertGreaterThan(boardReads(work), reads)

        press(panel, "o")
        XCTAssertEqual(panel.board.notice, "Only a closed ticket can be reopened; tkt_5d4c3b2a1f0e is open.")
        writer.script("close", .failure(.conflict))
        press(panel, "xy")
        await panel.board.work?.value
        XCTAssertEqual(
            panel.board.notice, "Close tkt_5d4c3b2a1f0e did not go through. Changed in Luuna since you opened it.")

        writer.script("close", .failure(.unavailable(.timedOut)))
        let unknownReads = boardReads(work)
        press(panel, "xy")
        await panel.board.work?.value
        XCTAssertEqual(
            panel.board.notice,
            "Close tkt_5d4c3b2a1f0e may have gone through: Luuna did not confirm it. The board has been read again; "
                + "check tkt_5d4c3b2a1f0e there.")
        XCTAssertGreaterThan(boardReads(work), unknownReads)
    }

    func testReopenIsOfferedWhereAClosedTicketIsShown() async throws {
        let work = SnapshotLuuna.workReader()
        work.set(
            "showTicket",
            Result { try JSONDecoder().decode(LuunaTicketRecord.self, from: Data(Self.closedDetail.utf8)) }
                .mapError { _ in LuunaReadFailure.undecodable })
        let setup = await makePanel(work: work)
        let panel = setup.panel
        let model = setup.model
        let writer = setup.writer
        press(panel, "bll")
        XCTAssertTrue(panel.handleKey(keyCode: 36))
        await model.luunaWork.refreshSelectedTicket()
        XCTAssertEqual(
            hints(panel), ["n New ticket", "e Edit ticket", "o Reopen ticket", "↵/h/esc Close detail", "q Hide"])
        press(panel, "x")
        XCTAssertEqual(panel.board.notice, "tkt_7f3a91c2e4b5 is already closed.")
        press(panel, "oy")
        await panel.board.work?.value
        XCTAssertEqual(writer.calls.map(\.command), ["reopen"])
        XCTAssertEqual(writer.calls.first?.revision, 3)
        XCTAssertTrue(panel.board.showsDetail)
    }
}

/// What a Board ticket key is tied to: the project it was pressed in, and whether the Board can write at all.
extension QuickPanelBoardTicketTests {
    /// A document or question keeps the project it was made in; switching the Board's project never redirects it.
    func testSavesGoToTheProjectTheDocumentWasOpenedIn() async throws {
        let setup = await makePanel()
        let panel = setup.panel
        panel.currentRoute = .board
        press(panel, "n")
        let document = try XCTUnwrap(setup.opened.documents.last)
        press(panel, "]")
        XCTAssertEqual(setup.model.luunaWork.observedProjectBinding?.projectID, "luuna")
        document.title = "Stays home"
        document.text = "Why\n\n## Acceptance criteria\n\n- Done\n"
        await document.save()
        XCTAssertEqual(setup.writer.calls.last?.projectID, "daily-workspace")
        guard case .saved = document.phase else { return XCTFail("Expected saved, got \(document.phase)") }
    }

    func testAReadOnlyBoardSaysWhyAndStartsNothing() async throws {
        let noWriter = await makePanel(writable: false)
        press(noWriter.panel, "bn")
        XCTAssertEqual(noWriter.panel.board.notice, "Read-only: this build cannot send ticket changes.")
        XCTAssertTrue(noWriter.opened.documents.isEmpty)

        let work = SnapshotLuuna.workReader()
        work.set("board", Result<LuunaBoard, LuunaReadFailure>.failure(.unauthorized))
        let setup = await makePanel(work: work)
        let panel = setup.panel
        let model = setup.model
        let writer = setup.writer
        let documents = setup.opened
        press(panel, "b")
        press(panel, "n")
        XCTAssertEqual(
            panel.board.notice, "Read-only: the token is missing or was refused (Settings › Luuna).")
        XCTAssertTrue(documents.documents.isEmpty)
        XCTAssertTrue(writer.calls.isEmpty)
        XCTAssertEqual(
            panel.boardReadOnlyReason, "the token is missing or was refused (Settings › Luuna)")
        XCTAssertEqual(model.luunaWork.board.state, .unauthorized)
    }

    /// e and x fix the project before their read; when [ / ] switches the Board during it, the answer is dropped, so
    /// no editor opens and nothing is asked for the project the Board moved to.
    func testATicketReadOverlappingAProjectSwitchIsDropped() async throws {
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
            press(panel, "]")
            XCTAssertEqual(setup.model.luunaWork.observedProjectBinding?.projectID, "luuna")
            gate.open()
            await panel.board.work?.value
            XCTAssertTrue(setup.opened.documents.isEmpty, key)
            XCTAssertNil(panel.board.confirmation, key)
            XCTAssertNil(panel.board.notice, key)
            XCTAssertTrue(setup.writer.calls.isEmpty, key)
        }
        let work = SnapshotLuuna.workReader()
        work.set("tickets", Result<[LuunaTicketRecord], LuunaReadFailure>.success([]))
        let control = await makePanel(work: work)
        control.panel.currentRoute = .board
        press(control.panel, "llx")
        await control.panel.board.work?.value
        XCTAssertEqual(control.panel.board.confirmation?.revision, 3, "Without a switch the read's revision is asked")
    }
}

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
