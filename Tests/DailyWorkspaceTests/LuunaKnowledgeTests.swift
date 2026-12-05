import DailyCore
import XCTest

@testable import DailyWorkspace

private final class ArgvSpy: LuunaCommandRunning, @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [[String]] = []
    var calls: [[String]] { lock.withLock { recorded } }

    func run(executable: URL, arguments: [String], environment: [String: String]) async throws
        -> QuickPanelCommandOutput
    {
        lock.withLock { recorded.append(arguments) }
        let json: String
        switch arguments.first {
        case "memory": json = LuunaKnowledgeFixtures.memory
        case "prompts": json = LuunaKnowledgeFixtures.prompts
        case "intent-show": json = LuunaKnowledgeFixtures.intent
        case "intent-proposals": json = LuunaKnowledgeFixtures.proposals
        default: json = "[]"
        }
        return QuickPanelCommandOutput(stdout: Data(json.utf8), exitStatus: 0)
    }
}

final class LuunaKnowledgeReaderTests: XCTestCase {
    private let executable = URL(fileURLWithPath: "/Users/fixture/.local/bin/lu")

    func testKnowledgeReadsUseExactArgvAndNeverAskForUserMemory() async throws {
        let spy = ArgvSpy()
        let reader = LuunaCLIReader(executable: executable, runner: spy)
        let memory = try await reader.memory("daily-workspace", .fixture)
        let prompts = try await reader.prompts("daily-workspace", .fixture)
        let intent = try await reader.intent("daily-workspace", .fixture)
        let proposals = try await reader.intentProposals("daily-workspace", .fixture)
        XCTAssertEqual(memory.count, 5)
        XCTAssertEqual(prompts.count, 4)
        XCTAssertEqual(intent.nodes.count, 4)
        XCTAssertEqual(proposals.first?.cites.first?.node, "n-goal2")
        XCTAssertEqual(
            spy.calls,
            [
                ["memory", "daily-workspace", "--json"], ["prompts", "daily-workspace", "--json"],
                ["intent-show", "daily-workspace", "--json"], ["intent-proposals", "daily-workspace", "--json"],
            ])
        XCTAssertFalse(spy.calls.joined().contains("--include-user"))
    }

    func testProjectIDsThatAreComponentVerbsNeverStartAProcess() async {
        let spy = ArgvSpy()
        let reader = LuunaCLIReader(executable: executable, runner: spy)
        for id in ["sync", "prune", "Recent"] {
            do {
                _ = try await reader.memory(id, .fixture)
                XCTFail("\(id) was read")
            } catch {
                XCTAssertEqual(error as? LuunaReadFailure, .refused(LuunaRefusal(status: 0, reason: nil)))
            }
        }
        for id in ["sync", "emit"] {
            await assertThrowsAsync { _ = try await reader.prompts(id, .fixture) }
        }
        for id in ["close", "claim", "--json", " padded", ""] {
            await assertThrowsAsync { _ = try await reader.tickets(id, .fixture) }
        }
        await assertThrowsAsync { _ = try await reader.intent("-x", .fixture) }
        XCTAssertEqual(spy.calls, [], "A refused id never launches lu")
    }

    func testAMissingProjectIsARefusedRecordNotAnUnsupportedRead() {
        let stdout = Data(#"{"error":"Memory listing refused: The runtime no longer has this record."}"#.utf8)
        XCTAssertEqual(
            LuunaCLIReader.classify(stdout, exitStatus: 1, command: "memory"),
            .refused(LuunaRefusal(status: 404, reason: nil)))
        XCTAssertEqual(
            LuunaCLIReader.classify(stdout, exitStatus: 1, command: "intent-show"),
            .refused(LuunaRefusal(status: 404, reason: nil)))
    }
}

private func assertThrowsAsync(
    _ body: () async throws -> Void, file: StaticString = #filePath, line: UInt = #line
) async {
    do {
        try await body()
        XCTFail("Expected an error", file: file, line: line)
    } catch {}
}

@MainActor
final class LuunaKnowledgeStoreTests: XCTestCase {
    func testPopulatedReadsRecordEachProjection() async {
        let reader = FakeLuunaKnowledgeReader()
        reader.populate()
        let store = LuunaKnowledgeStore(reader: reader)
        store.connect(origin: .standard, token: "tok", projectID: "daily-workspace")
        await store.refresh()
        XCTAssertEqual(store.memory.state, .populated)
        XCTAssertEqual(store.prompts.value?.count, 4)
        XCTAssertEqual(store.intent.state, .populated)
        XCTAssertEqual(store.proposals.value?.count, 1)
        XCTAssertEqual(Set(reader.calls.map(\.projectID)), ["daily-workspace"])
    }

    func testEmptyReadsAreEmptyNotFailures() async {
        let store = LuunaKnowledgeStore(reader: FakeLuunaKnowledgeReader())
        store.connect(origin: .standard, token: "tok", projectID: "daily-workspace")
        await store.refresh()
        XCTAssertEqual(store.memory.state, .empty)
        XCTAssertEqual(store.prompts.state, .empty)
        XCTAssertEqual(store.intent.state, .empty)
        XCTAssertEqual(store.proposals.state, .empty)
    }

    func testEverySourceStateIsKeptDistinct() async {
        let failures: [LuunaReadFailure] = [
            .unauthorized, .unsupported, .unavailable(.cannotConnect), .unavailable(.timedOut),
            .refused(LuunaRefusal(status: 404, reason: nil)), .undecodable,
        ]
        for failure in failures {
            let reader = FakeLuunaKnowledgeReader()
            reader.failAll(failure)
            let store = LuunaKnowledgeStore(reader: reader)
            store.connect(origin: .standard, token: "tok", projectID: "p")
            await store.refresh()
            XCTAssertEqual(store.memory.state, failure.state)
            XCTAssertEqual(store.intent.state, failure.state)
            XCTAssertNil(store.memory.value, "A failure is never shown as an empty project")
        }
    }

    func testNoTokenIsUnauthorizedAndNoProjectIsNotRead() async {
        let reader = FakeLuunaKnowledgeReader()
        let store = LuunaKnowledgeStore(reader: reader)
        store.connect(origin: .standard, token: nil, projectID: "p")
        await store.refresh()
        XCTAssertEqual(store.memory.state, .unauthorized)
        store.connect(origin: .standard, token: "tok", projectID: nil)
        await store.refresh()
        XCTAssertEqual(store.prompts.state, .unavailable(.notChecked))
        XCTAssertTrue(reader.calls.isEmpty)
    }

    func testAFailedRefreshKeepsTheLastGoodValueAsStale() async {
        let reader = FakeLuunaKnowledgeReader()
        reader.populate()
        let store = LuunaKnowledgeStore(reader: reader)
        store.connect(origin: .standard, token: "tok", projectID: "p")
        await store.refresh()
        reader.failAll(.unavailable(.cannotConnect))
        await store.refresh()
        XCTAssertEqual(store.memory.state, .unavailable(.cannotConnect))
        XCTAssertEqual(store.memory.value?.count, 5)
        XCTAssertTrue(store.memory.isShowingRetainedValue)
    }

    func testAUserScopedRecordIsRejectedBecauseUserMemoryWasNeverAskedFor() async {
        let reader = FakeLuunaKnowledgeReader()
        reader.set(
            "memory",
            LuunaKnowledgeFixtures.decode(
                [LuunaMemoryRecord].self,
                #"[{"id":"u","scope":"user","content":"private","provenance":"me","hash":"sha256:1"}]"#))
        let store = LuunaKnowledgeStore(reader: reader)
        store.connect(origin: .standard, token: "tok", projectID: "p")
        await store.refresh()
        XCTAssertEqual(store.memory.state, .partial)
        XCTAssertNil(store.memory.value)
    }

    func testAResponseForAnEarlierProjectIsDiscarded() async throws {
        let reader = FakeLuunaKnowledgeReader()
        reader.populate()
        let gate = reader.hold("memory")
        let store = LuunaKnowledgeStore(reader: reader)
        store.connect(origin: .standard, token: "tok", projectID: "first")
        let pending = Task { await store.refresh() }
        try await gate.waitForArrival()
        store.connect(origin: .standard, token: "tok", projectID: "second")
        gate.open()
        await pending.value
        XCTAssertNil(store.memory.value)
        XCTAssertEqual(store.memory.state, .unavailable(.notChecked))
    }
}

@MainActor
final class ProjectsLuunaSelectionTests: XCTestCase {
    func testALuunaProjectSelectsItsLinkedHubAndLinkingMovesTheLink() async throws {
        let root = try makeTemporaryVault(self)
        let appFolder = try makeTemporaryVault(self)
        try LoopVaultFixture.populate(root)
        let luuna = LuunaStore(reader: FakeLuunaReader(), token: "tok")
        let store = ProjectsStore(
            registry: AssociationRegistry(directory: WorkspaceDirectory(url: appFolder)), luuna: luuna,
            vaultRoot: root)
        await store.refresh()
        let binding = LuunaProjectBinding(origin: .standard, projectID: "daily-workspace")

        store.selectLuuna(binding)
        XCTAssertEqual(store.selectedLuuna, binding)
        XCTAssertNil(store.detail, "No hub is linked yet")
        XCTAssertEqual(luuna.selectedProject, binding, "The runtime reads the selected project with or without a hub")

        let alpha = try XCTUnwrap(store.hubs?.value.first { $0.slug == "alpha-hub" })
        XCTAssertNil(store.linkHub(path: alpha.path))
        XCTAssertEqual(store.detail?.hub.slug, "alpha-hub")
        XCTAssertEqual(store.hub(for: binding)?.slug, "alpha-hub")

        let other = try XCTUnwrap(store.hubs?.value.first { $0.slug == "x" })
        XCTAssertNil(store.linkHub(path: other.path))
        XCTAssertEqual(store.detail?.hub.slug, "x")
        XCTAssertEqual(store.associations.filter { $0.luuna == binding }.count, 1, "One hub per Luuna project")

        XCTAssertNil(store.unbindLuuna())
        XCTAssertNil(store.detail)
        XCTAssertEqual(store.selectedLuuna, binding, "Unlinking the note keeps the Luuna project selected")
    }

    func testLinkingWithoutALuunaProjectOrToAnUnknownNoteIsRefused() async throws {
        let root = try makeTemporaryVault(self)
        let appFolder = try makeTemporaryVault(self)
        try LoopVaultFixture.populate(root)
        let store = ProjectsStore(
            registry: AssociationRegistry(directory: WorkspaceDirectory(url: appFolder)), luuna: nil, vaultRoot: root)
        await store.refresh()
        XCTAssertNotNil(store.linkHub(path: "01-projects/x/x.md"))
        store.selectLuuna(LuunaProjectBinding(origin: .standard, projectID: "p"))
        XCTAssertNotNil(store.linkHub(path: "01-projects/not-there.md"))
        XCTAssertTrue(store.associations.isEmpty)
    }

    func testTheListShowsTheIdOnlyWhenTheNameHidesItAndTheLinkedNote() throws {
        let records = try JSONDecoder().decode(
            [LuunaProjectRecord].self,
            from: Data(#"[{"id":"luuna","name":"luuna"},{"id":"rer","name":"RealEstateRelated"}]"#.utf8))
        XCTAssertNil(LuunaProjectList.secondLine(records[0], hub: nil))
        XCTAssertEqual(LuunaProjectList.secondLine(records[1], hub: "Real estate"), "rer · Notes: Real estate")
    }
}
