import Foundation
import XCTest

@testable import AgentSessionsCore

final class ChildProcessTests: XCTestCase {
    func testDeadlineIncludesWaitingForAChildThatAlreadyClosedItsOutput() {
        let command = ["/bin/sh", "-c", "exec 1>&-; exec /bin/sleep 2"]
        XCTAssertNil(ChildProcess.run(command, timeout: 0.1, maxBytes: 100))
    }

    func testCapturesOutputAndExitStatus() throws {
        let command = ["/bin/sh", "-c", "printf hello; exit 4"]
        let output = try XCTUnwrap(ChildProcess.run(command, timeout: 2, maxBytes: 100))
        XCTAssertEqual(output.status, 4)
        // swiftlint:disable:next optional_data_string_conversion
        XCTAssertEqual(String(decoding: output.data, as: UTF8.self), "hello")
    }
}
