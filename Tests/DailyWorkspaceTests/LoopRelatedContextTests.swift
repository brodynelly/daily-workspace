import DailyCore
import SwiftUI
import XCTest

@testable import DailyWorkspace

@MainActor
final class LoopRelatedContextTests: XCTestCase {
    private func loop(_ title: String) -> OpenLoop {
        OpenLoop(
            authority: .local, nativeID: "1", title: title, kind: "task", nativeStatus: "open",
            isDoneInSource: false, observedAt: Date())
    }

    private func event(_ title: String) -> AgendaEvent {
        AgendaEvent(
            identifier: title, id: title, title: title, start: Date(), end: Date().addingTimeInterval(3600),
            isAllDay: false, calendarID: "c", calendarTitle: "C", color: .clear, location: nil)
    }

    func testUnreadSourcesSayWhyAndAreNeverNone() async {
        let context = LoopRelatedContext()
        let work = LuunaWorkStore(reader: FakeLuunaWorkReader())
        await context.load(
            loop("Finish the snapshot harness"), vaultRoot: nil, bindings: [], work: work, upcoming: nil)
        XCTAssertEqual(context.notes, .unavailable("No vault is chosen, so notes were not read."))
        XCTAssertEqual(
            context.tickets, .unavailable("No Luuna project is linked to a project note, so no tickets were read."))
        XCTAssertEqual(context.events, .unavailable("Calendar is not allowed, so events were not read."))
    }

    func testTicketsOfBoundProjectsMatchByTitleAndKeepTheirNativeStatus() async throws {
        let reader = SnapshotLuuna.workReader()
        let work = LuunaWorkStore(reader: reader)
        work.connect(origin: .standard, token: "tok", projectID: nil)
        let context = LoopRelatedContext()
        await context.load(
            loop("Finish the snapshot harness"), vaultRoot: nil,
            bindings: [LuunaProjectBinding(origin: .standard, projectID: "daily-workspace")], work: work,
            upcoming: [event("Snapshot harness demo"), event("Dentist")])
        guard case .read(let tickets, nil) = context.tickets else { return XCTFail("\(context.tickets)") }
        XCTAssertEqual(tickets.map(\.title), ["Screen snapshot harness"])
        XCTAssertEqual(tickets.first?.status, "in_progress", "Verbatim, beside the ticket")
        XCTAssertEqual(tickets.first?.shared, ["snapshot", "harness"])
        guard case .read(let events, nil) = context.events else { return XCTFail("\(context.events)") }
        XCTAssertEqual(events.map(\.title), ["Snapshot harness demo"])
    }

    func testAFailedTicketReadIsNamedNotDropped() async {
        let reader = FakeLuunaWorkReader()
        reader.set("tickets", Result<[LuunaTicketRecord], LuunaReadFailure>.failure(.unavailable(.timedOut)))
        let work = LuunaWorkStore(reader: reader)
        work.connect(origin: .standard, token: "tok", projectID: nil)
        let context = LoopRelatedContext()
        await context.load(
            loop("Finish the snapshot harness"), vaultRoot: nil,
            bindings: [LuunaProjectBinding(origin: .standard, projectID: "p")], work: work, upcoming: [])
        XCTAssertEqual(
            context.tickets, .unavailable("Tickets could not be read: p (the runtime did not answer in time)."))
    }

    /// Note paths are relative to the vault they were read from, so after another vault is chosen they are not
    /// offered (or opened) until that vault is read.
    func testNotesFromAPreviousVaultAreNotShownInANewOne() async throws {
        let first = try makeTemporaryVault(self)
        let second = try makeTemporaryVault(self)
        try Data("Snapshot harness plan".utf8).write(to: first.appendingPathComponent("snapshot-harness.md"))
        let context = LoopRelatedContext()
        let work = LuunaWorkStore(reader: FakeLuunaWorkReader())
        await context.load(
            loop("Finish the snapshot harness"), vaultRoot: first, bindings: [], work: work, upcoming: [])
        guard case .read(let notes, _) = context.notes(in: first) else { return XCTFail("\(context.notes)") }
        XCTAssertEqual(notes.map(\.path), ["snapshot-harness.md"])

        XCTAssertEqual(context.notes(in: second), .idle, "Read from another vault")
        XCTAssertEqual(context.notes(in: nil), .idle)
        await context.load(
            loop("Finish the snapshot harness"), vaultRoot: second, bindings: [], work: work, upcoming: [])
        XCTAssertEqual(context.notes(in: second), .read([], missing: nil))
        XCTAssertEqual(context.notes(in: first), .idle)
    }
}
