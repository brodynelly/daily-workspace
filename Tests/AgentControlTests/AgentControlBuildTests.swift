import XCTest

@testable import AgentSessionsCore

/// Tests that drive the built `agentctl` binary as a subprocess, the way agents call it.
final class AgentControlBuildTests: XCTestCase {
    static var binary: URL? {
        let products = Bundle(for: AgentControlBuildTests.self).bundleURL.deletingLastPathComponent()
        let url = products.appendingPathComponent("agentctl")
        return FileManager.default.isExecutableFile(atPath: url.path) ? url : nil
    }

    func testVersionPrintsSchema() throws {
        let binary = try XCTUnwrap(Self.binary, "agentctl must be built next to the test bundle")
        let process = Process()
        process.executableURL = binary
        process.arguments = ["version"]
        let output = Pipe()
        process.standardOutput = output
        try process.run()
        process.waitUntilExit()
        let text = String(bytes: output.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        XCTAssertEqual(process.terminationStatus, 0)
        XCTAssertTrue(text.contains("schema \(AgentStore.schemaVersion)"), text)
    }
}
