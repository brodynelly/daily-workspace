import XCTest

@testable import DailyCore

final class VaultCommandsCoreTests: XCTestCase {
    private let note = "---\ntitle: Day\n---\n# Day\n\n## Plan\n- a\n\n## Log\n- 09:00 start\n\n## Notes\nfree text\n"

    func testHeadingsSkipFrontMatterFencesAndNonHeadings() {
        let text = "---\n# not a heading\n---\n# One\n```\n## Fenced\n```\n#tag\n## Two ##\n####### seven\n"
        XCTAssertEqual(NoteSections.headings(in: text).map(\.title), ["One", "Two"])
        XCTAssertEqual(NoteSections.headings(in: text).map(\.level), [1, 2])
    }

    func testLeadingByteOrderMarkDoesNotHideFirstHeadingOrShiftInsertion() throws {
        let text = "\u{FEFF}## Log\r\n- one\r\n\r\n## Next\r\n"
        let expected = "\u{FEFF}## Log\r\n- one\r\n- two\r\n\r\n## Next\r\n"
        XCTAssertEqual(NoteSections.headings(in: text).map(\.title), ["Log", "Next"])
        let updated = try NoteSections.inserting("- two\r\n", under: "Log", in: text)
        XCTAssertEqual(Data(updated.utf8), Data(expected.utf8))
    }

    func testLeadingByteOrderMarkDoesNotExposeFrontMatterAsHeadings() throws {
        let text = "\u{FEFF}---\n# Log\n---\n## Log\n- one\n"
        let expected = "\u{FEFF}---\n# Log\n---\n## Log\n- one\n- two\n"
        XCTAssertEqual(NoteSections.headings(in: text).map(\.title), ["Log"])
        let updated = try NoteSections.inserting("- two\n", under: "Log", in: text)
        XCTAssertEqual(Data(updated.utf8), Data(expected.utf8))
    }

    func testALongerFenceIsOnlyClosedByAMatchingFence() throws {
        let text = "## Log\n- 09:00 a\n````md\n```\n## Inside\n```\n````\n## Next\n"
        XCTAssertEqual(NoteSections.headings(in: text).map(\.title), ["Log", "Next"])
        XCTAssertEqual(
            try NoteSections.inserting("- 10:00 b\n", under: "Log", in: text),
            "## Log\n- 09:00 a\n````md\n```\n## Inside\n```\n````\n- 10:00 b\n## Next\n")
    }

    func testInsertingAddsLinesAtTheEndOfTheSectionOnly() throws {
        let result = try NoteSections.inserting("- 10:00 b\n", under: "log", in: note)
        XCTAssertEqual(
            result,
            "---\ntitle: Day\n---\n# Day\n\n## Plan\n- a\n\n## Log\n- 09:00 start\n- 10:00 b\n\n## Notes\nfree text\n")
        let plan = try NoteSections.inserting("- x\n", under: "## Plan", in: note)
        XCTAssertTrue(plan.contains("## Plan\n- a\n- x\n\n## Log"))
        let diff = LineDiff(before: note, after: result)
        XCTAssertEqual(diff.removed, 0, "insertion never changes existing lines")
        XCTAssertEqual(diff.added, 1)
    }

    func testHeadingsIndentedUpToThreeSpacesAreSections() throws {
        let text = "## Log\n- a\n   ## Notes\ntext\n    ## Code\n"
        XCTAssertEqual(NoteSections.headings(in: text).map(\.title), ["Log", "Notes"])
        XCTAssertEqual(
            try NoteSections.inserting("- b\n", under: "Log", in: text),
            "## Log\n- a\n- b\n   ## Notes\ntext\n    ## Code\n")
    }

    func testFourSpaceIndentedBackticksDoNotOpenAFence() throws {
        let text = "## Log\n- a\n\n    ```\n\n## Notes\nother text\n"
        XCTAssertEqual(NoteSections.headings(in: text).map(\.title), ["Log", "Notes"])
        XCTAssertEqual(
            try NoteSections.inserting("- b\n", under: "Log", in: text),
            "## Log\n- a\n\n    ```\n- b\n\n## Notes\nother text\n")
    }

    func testInsertingKeepsCRLFAndAMissingFinalNewline() throws {
        XCTAssertEqual(
            try NoteSections.inserting("- two\r\n", under: "A", in: "# A\r\n- one\r\n# B\r\n"),
            "# A\r\n- one\r\n- two\r\n# B\r\n")
        XCTAssertEqual(try NoteSections.inserting("- two\n", under: "A", in: "# A\n- one"), "# A\n- one\n- two")
    }

    func testMissingAndRepeatedHeadingsAreReported() {
        XCTAssertThrowsError(try NoteSections.inserting("x\n", under: "Zed", in: note)) { error in
            XCTAssertEqual(error as? NoteSections.Failure, .notFound(available: ["Day", "Plan", "Log", "Notes"]))
        }
        XCTAssertThrowsError(try NoteSections.inserting("x\n", under: "Log", in: "## Log\n## Log\n")) { error in
            XCTAssertEqual(error as? NoteSections.Failure, .ambiguous(count: 2))
        }
    }

    func testCaptureBulletsAreTimestampedAndKeepCheckboxes() {
        XCTAssertEqual(
            VaultCapture.bullets("milk\n\n- [ ] call Sam\n* eggs", time: "09:05"),
            "- 09:05 milk\n- [ ] 09:05 call Sam\n- 09:05 eggs\n")
        XCTAssertNil(VaultCapture.bullets(" \n", time: "09:05"))
        XCTAssertNil(VaultCapture.bullets(Array(repeating: "x", count: 51).joined(separator: "\n"), time: "09:05"))
        let day = LocalDay(year: 2026, month: 12, day: 2)
        XCTAssertEqual(VaultCapture.inboxPath(folder: "/00-inbox/", day: day), "00-inbox/2026-12-02 captures.md")
        XCTAssertEqual(VaultCapture.inboxPath(folder: "", day: day), "00-inbox/2026-12-02 captures.md")
        let utc = TimeZone(identifier: "UTC") ?? .current
        XCTAssertEqual(VaultCapture.time(Date(timeIntervalSince1970: 3_660), timeZone: utc), "01:01")
    }

    func testStableShuffleIsRepeatableAndSeedDependent() {
        var first = StableShuffle(seed: "2026-12-02")
        var second = StableShuffle(seed: "2026-12-02")
        var other = StableShuffle(seed: "2026-12-03")
        let items = Array(0..<30)
        let order = first.shuffled(items)
        XCTAssertEqual(order, second.shuffled(items))
        XCTAssertNotEqual(order, other.shuffled(items))
        XCTAssertEqual(order.sorted(), items)
    }

    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func file(_ path: String, daysAgo: Double) -> VaultFile {
        VaultFile(
            path: path, url: URL(fileURLWithPath: "/vault/" + path), size: 10,
            modified: now.addingTimeInterval(-daysAgo * 86_400))
    }

    private var files: [VaultFile] {
        [
            file("00-inbox/a.md", daysAgo: 1), file("00-inbox/b.md", daysAgo: 40),
            file("01-projects/x/hub.md", daysAgo: 3), file("top.md", daysAgo: 100),
        ]
    }

    func testListingsSortFilterAndShowSubfolders() {
        let inbox = VaultCatalog.list(files, .init(folder: "00-inbox/", sort: .oldest, limit: 1), now: now)
        XCTAssertEqual(inbox.folder, "00-inbox")
        XCTAssertEqual(inbox.notes.map(\.path), ["00-inbox/b.md"])
        XCTAssertEqual(inbox.notes.first?.ageDays, 40)
        XCTAssertEqual(inbox.total, 2)
        XCTAssertTrue(inbox.truncated)

        let recent = VaultCatalog.list(files, .init(modifiedWithinDays: 5, limit: 10), now: now)
        XCTAssertEqual(recent.notes.map(\.path), ["00-inbox/a.md", "01-projects/x/hub.md"])
        XCTAssertEqual(recent.folders, [.init(path: "00-inbox", notes: 2), .init(path: "01-projects", notes: 1)])
        XCTAssertFalse(recent.truncated)
    }

    func testResurfacingPicksOnlyOldNotesInAStableOrder() {
        let picked = VaultCatalog.resurfacing(files, minAgeDays: 30, limit: 5, now: now, seed: "seed")
        XCTAssertEqual(Set(picked.map(\.path)), ["00-inbox/b.md", "top.md"])
        XCTAssertEqual(picked, VaultCatalog.resurfacing(files, minAgeDays: 30, limit: 5, now: now, seed: "seed"))
        XCTAssertEqual(VaultCatalog.resurfacing(files, minAgeDays: 30, limit: 1, now: now, seed: "seed").count, 1)
    }
}
