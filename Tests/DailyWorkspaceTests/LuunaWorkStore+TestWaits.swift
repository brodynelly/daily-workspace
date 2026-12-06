import XCTest

@testable import DailyWorkspace

extension LuunaWorkStore {
    /// Waits (up to two seconds) for the open ticket's detail read that the Board started when the ticket was opened.
    /// A second `refreshSelectedTicket()` from a test would race it: only the newest read of a selection is kept, so
    /// the test's read can be discarded in favour of the Board's.
    func waitForSelectedTicketDetail(file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<80 {
            if selectedTicket.value != nil { return }
            try? await Task.sleep(for: .milliseconds(25))
        }
        XCTFail("The open ticket's detail was never read", file: file, line: line)
    }
}
