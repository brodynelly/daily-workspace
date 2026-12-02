import XCTest

@testable import DailyWorkspace

/// Vault-safety invariant 5: a discarded conflict version is kept, byte for byte, before anything is dropped.
final class RecoveryStoreTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("recovery-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    func testStashKeepsExactBytesPrivatelyUnderASafeName() throws {
        let text = "a\r\n日本"
        try RecoveryStore(folder: folder).stash(text, label: "my-version")

        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        XCTAssertEqual(names.count, 1)
        let name = try XCTUnwrap(names.first)
        XCTAssertTrue(name.hasSuffix(".md"))
        XCTAssertTrue(name.contains("my-version"))
        XCTAssertFalse(name.contains(":"))
        let file = folder.appendingPathComponent(name)
        XCTAssertEqual(try Data(contentsOf: file), Data(text.utf8))
        let mode = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(mode?.intValue, 0o600)
    }

    func testEveryStashIsKept() throws {
        let store = RecoveryStore(folder: folder)
        try store.stash("one", label: "mine")
        try store.stash("two", label: "mine")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).count, 2)
    }

    func testNoFolderRefusesSoNothingIsDiscarded() {
        XCTAssertThrowsError(try RecoveryStore(folder: nil).stash("text", label: "mine"))
    }
}
