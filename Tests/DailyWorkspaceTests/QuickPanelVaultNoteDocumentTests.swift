import DailyCore
import XCTest

@testable import DailyWorkspace

/// The popup editor's vault saves (`QuickPanelVaultNote`), on a temporary vault: exact bytes, snapshot-checked
/// saves, create-only new notes, recovery before reload, and nothing outside the write scope. Shared setup; the
/// tests are in the two subclasses below.
@MainActor
class QuickPanelVaultNoteTestCase: XCTestCase {
    fileprivate var root: URL!
    fileprivate var model: AppModel!
    fileprivate var recovery: FakeRecovery!
    fileprivate var copied: [String] = []
    fileprivate var savedPaths: [String] = []
    /// What the saved file held when the save reported it saved.
    fileprivate var bytesAtSave: [String: Data] = [:]

    override func setUp() async throws {
        root = try makeTemporaryVault(self)
        try write(
            #"{"folder": "250-daily", "format": "YYYY/MM-MMM/YYYY-MM-DD-dddd", "template": "templates/daily-note"}"#,
            to: root.appendingPathComponent(".obsidian/daily-notes.json"))
        try write(
            "# {{title}}\n\n## Daily Note\n\n## Work\n", to: root.appendingPathComponent("templates/daily-note.md"))
        try write("# Old idea\n", to: root.appendingPathComponent("00-inbox/old-idea.md"))
        model = AppModel(dependencies: .test())
        model.useVault(at: root)
        XCTAssertNotNil(model.vaultSession.vault)
        recovery = FakeRecovery()
        copied = []
        savedPaths = []
        bytesAtSave = [:]
    }

    fileprivate var services: QuickPanelVaultNote.Services {
        QuickPanelVaultNote.Services(
            recovery: recovery, copy: { [weak self] in self?.copied.append($0) },
            saved: { [weak self] path in
                guard let self else { return }
                self.savedPaths.append(path)
                self.bytesAtSave[path] = try? Data(contentsOf: self.root.appendingPathComponent(path))
            })
    }

    fileprivate var todayPath: String {
        get throws { "250-daily/" + (try MomentFormat().string("YYYY/MM-MMM/YYYY-MM-DD-dddd", for: Date())) + ".md" }
    }

    fileprivate func bytes(_ path: String) throws -> Data { try Data(contentsOf: root.appendingPathComponent(path)) }

    fileprivate func writeBytes(_ data: Data, _ path: String) throws {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
    }

    /// Every file under the vault (hidden ones included), so a test can assert nothing new appeared.
    fileprivate func allFiles() -> Set<String> {
        let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)
        var found = Set<String>()
        while let url = enumerator?.nextObject() as? URL {
            let path = url.resolvingSymlinksInPath().path
            found.insert(String(path.dropFirst(root.resolvingSymlinksInPath().path.count)))
        }
        return found
    }

    fileprivate func action(_ id: String, _ document: QuickPanelNoteDocument) async throws {
        let action = try XCTUnwrap(document.actions.first { $0.id == id }, "No ⌘K action \(id)")
        await action.perform()
    }

}

/// Existing notes: exact bytes, conflicts, Reload from Disk and Copy My Version, and the write scope.
final class QuickPanelVaultNoteDocumentTests: QuickPanelVaultNoteTestCase {

    func testSavesTheLoadedBytesPlusEditsExactly() async throws {
        let original = Data([0xEF, 0xBB, 0xBF]) + Data("# Raw\r\n\r\n- one\r\n- two".utf8)
        try writeBytes(original, "00-inbox/raw.md")
        let document = try QuickPanelVaultNote.open(
            "00-inbox/raw.md", kind: .note, title: "raw", model: model, services: services)
        XCTAssertTrue(document.text.utf8.elementsEqual(original), "Loaded with its BOM, CRLF and no final newline")
        XCTAssertEqual(document.location, "00-inbox/raw.md")
        XCTAssertEqual(document.initialCursor, document.text.utf16.count)
        XCTAssertFalse(document.isNew)

        document.text += "\r\n- three"
        await document.save()
        guard case .saved = document.phase else { return XCTFail("Not saved: \(document.phase)") }
        XCTAssertEqual(try bytes("00-inbox/raw.md"), original + Data("\r\n- three".utf8))
        XCTAssertEqual(bytesAtSave["00-inbox/raw.md"], original + Data("\r\n- three".utf8), "On disk before .saved")
        XCTAssertFalse(document.isDirty)

        document.text += "\r\n- four"
        await document.save()
        guard case .saved = document.phase else { return XCTFail("The second save uses the new snapshot") }
        XCTAssertEqual(try bytes("00-inbox/raw.md"), original + Data("\r\n- three\r\n- four".utf8))
    }

    func testAChangeOnDiskIsAConflictAndNothingIsWritten() async throws {
        let document = try QuickPanelVaultNote.open(
            "00-inbox/old-idea.md", kind: .note, title: "old idea", model: model, services: services)
        try write("# Old idea\nedited in Obsidian\n", to: root.appendingPathComponent("00-inbox/old-idea.md"))
        document.text += "mine\n"
        await document.save()
        XCTAssertEqual(document.phase, .conflict("Changed on disk since you opened it"))
        XCTAssertEqual(
            try contents(of: root.appendingPathComponent("00-inbox/old-idea.md")), "# Old idea\nedited in Obsidian\n")
        XCTAssertEqual(document.text, "# Old idea\nmine\n", "The editor keeps the user's text")
        XCTAssertTrue(savedPaths.isEmpty)

        try await action("copy", document)
        XCTAssertEqual(copied, ["# Old idea\nmine\n"])
    }

    func testReloadKeepsTheEditsInRecoveryFirst() async throws {
        let document = try QuickPanelVaultNote.open(
            "00-inbox/old-idea.md", kind: .note, title: "old idea", model: model, services: services)
        try write("# Old idea\nfrom disk\n", to: root.appendingPathComponent("00-inbox/old-idea.md"))
        document.text += "mine\n"
        await document.save()
        var textWhenKept: String?
        recovery.afterStash = { MainActor.assumeIsolated { textWhenKept = document.text } }

        try await action("reload", document)
        XCTAssertEqual(recovery.stashed.map(\.label), ["my-version"])
        XCTAssertEqual(recovery.stashed.map(\.text), ["# Old idea\nmine\n"])
        XCTAssertEqual(textWhenKept, "# Old idea\nmine\n", "Kept before anything was reloaded")
        XCTAssertEqual(document.text, "# Old idea\nfrom disk\n")
        XCTAssertFalse(document.isDirty)
        XCTAssertEqual(document.phase, .idle)

        document.text += "after reload\n"
        await document.save()
        guard case .saved = document.phase else { return XCTFail("Saves against the reloaded snapshot") }
        XCTAssertEqual(
            try contents(of: root.appendingPathComponent("00-inbox/old-idea.md")),
            "# Old idea\nfrom disk\nafter reload\n")
    }

    func testReloadDiscardsNothingWhenRecoveryFails() async throws {
        let document = try QuickPanelVaultNote.open(
            "00-inbox/old-idea.md", kind: .note, title: "old idea", model: model, services: services)
        try write("# Old idea\nfrom disk\n", to: root.appendingPathComponent("00-inbox/old-idea.md"))
        document.text += "mine\n"
        await document.save()
        recovery.fails = true

        try await action("reload", document)
        XCTAssertTrue(recovery.stashed.isEmpty)
        XCTAssertEqual(document.text, "# Old idea\nmine\n", "Nothing is reloaded over text that was not kept")
        guard case .failed(let reason) = document.phase else { return XCTFail("The failure is shown") }
        XCTAssertTrue(reason.contains("recovery folder"))
        XCTAssertEqual(try contents(of: root.appendingPathComponent("00-inbox/old-idea.md")), "# Old idea\nfrom disk\n")
    }

    func testASaveAfterTheNoteWasRemovedWritesNothing() async throws {
        let url = root.appendingPathComponent("00-inbox/old-idea.md")
        let document = try QuickPanelVaultNote.open(
            "00-inbox/old-idea.md", kind: .note, title: "old idea", model: model, services: services)
        try FileManager.default.removeItem(at: url)
        document.text += "mine\n"
        await document.save()
        XCTAssertEqual(document.phase, .conflict("Removed from disk since you opened it"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path), "Nothing is recreated")

        try await action("reload", document)
        guard case .failed = document.phase else { return XCTFail("Nothing to reload is shown") }
        XCTAssertEqual(document.text, "# Old idea\nmine\n", "The text stays in the editor")
        XCTAssertTrue(recovery.stashed.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testNotesOutsideTheWriteScopeDoNotOpen() throws {
        try write("# T\n", to: root.appendingPathComponent("templates/other.md"))
        try write("# B\n", to: root.appendingPathComponent("00-inbox/plan-board.md"))
        for path in ["templates/other.md", "00-inbox/plan-board.md", "../outside.md", "00-inbox/old-idea.txt"] {
            XCTAssertThrowsError(
                try QuickPanelVaultNote.open(path, kind: .note, title: "x", model: model, services: services), path)
        }
    }

    func testUnsavedEditsInTheNotesEditorBlockTheSameNote() throws {
        model.openNote("00-inbox/old-idea.md", navigate: false)
        model.document.userEdited("# Old idea\nunsaved in Notes\n")
        XCTAssertThrowsError(
            try QuickPanelVaultNote.open(
                "00-inbox/old-idea.md", kind: .note, title: "old idea", model: model, services: services))
    }

}

/// Today's daily note and new fleeting notes: create-only, at the resolver's or the inbox path, never in an excluded
/// folder or the vault root.
final class QuickPanelVaultNewNoteTests: QuickPanelVaultNoteTestCase {

    func testTodayOpensTheWholeNoteAtTheEndOfItsDailyNoteSection() throws {
        let note = "---\ntype: daily\n---\n\n# Today\n\n## Daily Note\n\n- first\n- second\n\n## Work\n\n- w\n"
        try write(note, to: root.appendingPathComponent(try todayPath))
        let document = try QuickPanelVaultNote.today(model: model, services: services)
        XCTAssertEqual(document.kind, .dailyNote)
        XCTAssertEqual(document.text, note, "The whole note, exactly as read")
        XCTAssertEqual(document.location, try todayPath)
        XCTAssertFalse(document.isNew)
        XCTAssertTrue((note as NSString).substring(to: document.initialCursor).hasSuffix("- second"))
    }

    func testANewDailyNoteIsCreatedOnlyAtTheResolverPath() async throws {
        let today = try todayPath
        let before = allFiles()
        let document = try QuickPanelVaultNote.today(model: model, services: services)
        XCTAssertTrue(document.isNew)
        XCTAssertEqual(document.location, today)
        let title = (today as NSString).lastPathComponent.dropLast(3)
        XCTAssertTrue(document.text.hasPrefix("# \(title)\n\n## Daily Note\n"), "The rendered daily template")
        XCTAssertTrue((document.text as NSString).substring(to: document.initialCursor).hasSuffix("## Daily Note"))
        XCTAssertEqual(allFiles(), before, "Opening writes nothing")

        document.text += "- added\n"
        await document.save()
        guard case .saved = document.phase else { return XCTFail("Not saved: \(document.phase)") }
        XCTAssertEqual(try bytes(today), Data(document.text.utf8))
        XCTAssertEqual(bytesAtSave[today], Data(document.text.utf8))
        XCTAssertFalse(document.isNew)
        let added = allFiles().subtracting(before)
        XCTAssertTrue(added.allSatisfy { "/\(today)".hasPrefix($0) }, "Only the note and its folders: \(added)")
        XCTAssertTrue(added.contains("/\(today)"))
    }

    func testANewDailyNoteIsNotCreatedWhenTheSettingsMovedIt() async throws {
        let document = try QuickPanelVaultNote.today(model: model, services: services)
        try write(
            #"{"folder": "260-daily", "format": "YYYY-MM-DD", "template": "templates/daily-note"}"#,
            to: root.appendingPathComponent(".obsidian/daily-notes.json"))
        let before = allFiles()
        await document.save()
        guard case .failed = document.phase else { return XCTFail("A moved destination is refused") }
        XCTAssertEqual(allFiles(), before)
    }

    func testANewDailyNoteThatAppearedMeanwhileIsNeverReplaced() async throws {
        let document = try QuickPanelVaultNote.today(model: model, services: services)
        try write("# Made in Obsidian\n", to: root.appendingPathComponent(try todayPath))
        document.text += "- mine\n"
        await document.save()
        guard case .conflict = document.phase else { return XCTFail("Expected a conflict, got \(document.phase)") }
        XCTAssertEqual(try contents(of: root.appendingPathComponent(try todayPath)), "# Made in Obsidian\n")

        try await action("reload", document)
        XCTAssertEqual(recovery.stashed.map(\.label), ["my-version"])
        XCTAssertEqual(document.text, "# Made in Obsidian\n")
        XCTAssertFalse(document.isNew, "The adopted file is the note now")
        XCTAssertFalse(document.canSave, "⌘S does not rewrite the same bytes")
        document.text += "- now\n"
        await document.save()
        XCTAssertEqual(try contents(of: root.appendingPathComponent(try todayPath)), "# Made in Obsidian\n- now\n")
    }

    func testDailyNotesInExcludedFoldersOrTheRootAreRefused() throws {
        let settings = root.appendingPathComponent(".obsidian/daily-notes.json")
        for folder in ["_daily", "04-archive/daily", "templates", ""] {
            try write(#"{"folder": "\#(folder)", "format": "YYYY-MM-DD"}"#, to: settings)
            let before = allFiles()
            XCTAssertThrowsError(try QuickPanelVaultNote.today(model: model, services: services), folder)
            XCTAssertEqual(allFiles(), before, "Nothing created for \(folder)")
        }
    }

    func testFleetingNoteFollowsItsTitleAndIsCreatedOnce() async throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let document = try QuickPanelVaultNote.fleeting(model: model, services: services, now: now)
        XCTAssertEqual(document.kind, .fleetingNote)
        XCTAssertTrue(document.titleIsEditable)
        XCTAssertEqual(document.titlePlaceholder, "Note title")
        XCTAssertTrue(document.isNew)
        XCTAssertEqual(document.location, "00-inbox/")
        XCTAssertTrue(document.text.hasPrefix("---\ntype: note\ntags:\n  - capture\n---\n\n# \n\n## Captures\n"))
        XCTAssertTrue(document.text.contains("Daily: [[250-daily/"))
        XCTAssertEqual(document.initialCursor, document.text.utf16.count)
        XCTAssertFalse(document.actions.contains { $0.id == "reload" }, "Nothing on disk to reload yet")

        document.title = "Fresh"
        XCTAssertTrue(document.text.contains("---\n\n# Fresh\n\n## Captures\n"), "The heading follows the title")
        document.title = "Fresh Idea!"
        XCTAssertTrue(document.text.contains("---\n\n# Fresh Idea!\n\n## Captures\n"))
        XCTAssertEqual(document.location, "00-inbox/fresh-idea.md")
        document.text += "A thought\n"
        await document.save()
        guard case .saved = document.phase else { return XCTFail("Not saved: \(document.phase)") }
        XCTAssertEqual(try bytes("00-inbox/fresh-idea.md"), Data(document.text.utf8))
        XCTAssertEqual(bytesAtSave["00-inbox/fresh-idea.md"], Data(document.text.utf8))
        XCTAssertEqual(savedPaths, ["00-inbox/fresh-idea.md"])
        XCTAssertTrue(document.actions.contains { $0.id == "reload" })

        XCTAssertTrue(
            try contents(of: root.appendingPathComponent("00-inbox/fresh-idea.md")).contains("# Fresh Idea!\n"))
        XCTAssertFalse(document.titleIsEditable, "A created note's title is locked")

        document.title = "Renamed"
        XCTAssertEqual(document.location, "00-inbox/fresh-idea.md", "A created note is never renamed")
        XCTAssertFalse(document.text.contains("# Renamed"), "After the first save the heading is fixed too")
        document.text += "More\n"
        await document.save()
        XCTAssertTrue(try contents(of: root.appendingPathComponent("00-inbox/fresh-idea.md")).hasSuffix("More\n"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("00-inbox/renamed.md").path))
    }

    func testAFleetingHeadingEditedByHandIsNeverOverwritten() async throws {
        let document = try QuickPanelVaultNote.fleeting(model: model, services: services)
        document.title = "Draft"
        document.text = document.text.replacingOccurrences(of: "\n# Draft\n", with: "\n# My Own Heading\n")
        document.title = "Draft Two"
        XCTAssertTrue(document.text.contains("\n# My Own Heading\n"))
        XCTAssertFalse(document.text.contains("# Draft"))
        XCTAssertEqual(document.location, "00-inbox/draft-two.md", "The path still follows the title")
        await document.save()
        guard case .saved = document.phase else { return XCTFail("Not saved: \(document.phase)") }
        XCTAssertEqual(try bytes("00-inbox/draft-two.md"), Data(document.text.utf8), "Exactly what the editor shows")
    }

    func testFleetingRefusesAnEmptyTitleAnExistingFileAndExcludedPaths() async throws {
        let document = try QuickPanelVaultNote.fleeting(model: model, services: services)
        let before = allFiles()
        for title in ["", "  ", "!!! 123"] {
            document.title = title
            await document.save()
            guard case .failed = document.phase else { return XCTFail("Title \(title) is refused") }
        }
        document.title = "Old Idea"
        await document.save()
        XCTAssertEqual(
            document.phase,
            .failed("00-inbox/old-idea.md already exists. Nothing was written; give the note another title."))
        XCTAssertEqual(try contents(of: root.appendingPathComponent("00-inbox/old-idea.md")), "# Old idea\n")

        document.title = "Sprint Board"
        await document.save()
        guard case .failed = document.phase else { return XCTFail("A generated-board name is out of scope") }
        XCTAssertEqual(allFiles(), before)
        XCTAssertTrue(savedPaths.isEmpty)
    }

    func testFoldersHoldingARepositoryAreRefusedAtOpenAndAtSave() async throws {
        let daily = try QuickPanelVaultNote.today(model: model, services: services)
        let fleeting = try QuickPanelVaultNote.fleeting(model: model, services: services)
        for folder in ["250-daily/.git", "00-inbox/.git"] {
            try FileManager.default.createDirectory(
                at: root.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
        let before = allFiles()
        await daily.save()
        fleeting.title = "Fresh"
        await fleeting.save()
        for document in [daily, fleeting] {
            guard case .failed = document.phase else { return XCTFail("The file-system exclusion applies at save") }
        }
        XCTAssertEqual(allFiles(), before)
        XCTAssertThrowsError(try QuickPanelVaultNote.today(model: model, services: services))
        XCTAssertThrowsError(try QuickPanelVaultNote.fleeting(model: model, services: services))
    }

    func testSymlinkedDailyAndInboxFoldersAreRefused() throws {
        let files = FileManager.default
        try files.createDirectory(at: root.appendingPathComponent("real-daily"), withIntermediateDirectories: true)
        try files.createSymbolicLink(
            at: root.appendingPathComponent("250-daily"), withDestinationURL: root.appendingPathComponent("real-daily"))
        try files.moveItem(at: root.appendingPathComponent("00-inbox"), to: root.appendingPathComponent("real-inbox"))
        try files.createSymbolicLink(
            at: root.appendingPathComponent("00-inbox"), withDestinationURL: root.appendingPathComponent("real-inbox"))
        let before = allFiles()
        XCTAssertThrowsError(try QuickPanelVaultNote.today(model: model, services: services))
        XCTAssertThrowsError(try QuickPanelVaultNote.fleeting(model: model, services: services))
        XCTAssertEqual(allFiles(), before)
        XCTAssertEqual(try files.contentsOfDirectory(atPath: root.appendingPathComponent("real-daily").path), [])
    }

    func testFoldersThatBecomeSymlinksAfterOpeningAreRefusedAtSave() async throws {
        let files = FileManager.default
        let outside = try makeTemporaryVault(self)
        let daily = try QuickPanelVaultNote.today(model: model, services: services)
        let fleeting = try QuickPanelVaultNote.fleeting(model: model, services: services)
        try files.createSymbolicLink(at: root.appendingPathComponent("250-daily"), withDestinationURL: outside)
        try files.moveItem(at: root.appendingPathComponent("00-inbox"), to: root.appendingPathComponent("real-inbox"))
        try files.createSymbolicLink(at: root.appendingPathComponent("00-inbox"), withDestinationURL: outside)
        let before = allFiles()

        await daily.save()
        guard case .failed = daily.phase else { return XCTFail("Daily: \(daily.phase)") }
        fleeting.title = "Fresh"
        await fleeting.save()
        guard case .failed = fleeting.phase else { return XCTFail("Fleeting: \(fleeting.phase)") }
        XCTAssertEqual(allFiles(), before)
        XCTAssertEqual(try files.contentsOfDirectory(atPath: outside.path), [], "Nothing leaves the vault")
        XCTAssertTrue(savedPaths.isEmpty)
    }
}
