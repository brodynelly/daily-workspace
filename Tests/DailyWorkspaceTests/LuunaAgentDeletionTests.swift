import DailyCore
import XCTest

@testable import DailyWorkspace

/// Delete all history with the Luuna engine, and the agent token read that decides whether the chat can ask.
@MainActor
final class LuunaAgentDeletionTests: XCTestCase {
    private var host: FakeLuunaAgentHost!
    private var engine: LuunaAgentEngine!

    override func setUp() async throws {
        let luunaKeys = FakeKeyStore()
        luunaKeys.fake(LuunaAgentCredentials.tokenAccount).key = String(repeating: "ab", count: 32)
        host = FakeLuunaAgentHost()
        var credentials = LuunaAgentCredentials(keys: luunaKeys)
        credentials.randomBytes = { Data(repeating: 7, count: $0) }
        engine = LuunaAgentEngine(credentials: credentials, locator: FakeAgentSocketLocator(), connector: host)
        engine.runtimeConnection = { LuunaConnection(origin: .standard, token: "runtime-token") }
    }

    func testDeleteAllAsksLuunaToDeleteEveryOtherConversationIncludingOnesFromEarlierLaunches() async {
        host.respond = { message in
            switch message.type {
            case "hello": return [HostLine.helloOK(message.id)]
            case "delete_all": return [HostLine.deletedAll(message.id, count: 3)]
            default: return []
            }
        }
        let kept = UUID()
        engine.remember(kept, as: "c-kept")
        engine.remember(UUID(), as: "c-old")

        engine.discardAll(except: kept)
        await engine.deletion?.value

        XCTAssertEqual(host.messages("delete_all").map { $0.object["keep"] as? [String] }, [["c-kept"]])
        XCTAssertTrue(host.messages("delete").isEmpty, "one delete_all covers ids this launch never saw")
        XCTAssertTrue(engine.knows(kept))
    }

    func testDeleteAllWithNothingKeptKeepsNothing() async {
        host.respond = { message in
            switch message.type {
            case "hello": return [HostLine.helloOK(message.id)]
            case "delete_all": return [HostLine.deletedAll(message.id, count: 0)]
            default: return []
            }
        }
        engine.discardAll(except: nil)
        await engine.deletion?.value

        XCTAssertEqual(host.messages("delete_all").map { $0.object["keep"] as? [String] }, [[]])
    }

    func testAHostWithoutDeleteAllGetsADeleteForEachKnownConversation() async {
        host.respond = { message in
            switch message.type {
            case "hello": return [HostLine.helloOK(message.id)]
            case "delete_all": return [HostLine.error(message.id, "unknown_type")]
            case "delete": return [HostLine.deleted(message.id)]
            default: return []
            }
        }
        let kept = UUID()
        engine.remember(kept, as: "c-kept")
        engine.remember(UUID(), as: "c-old")

        engine.discardAll(except: kept)
        await engine.deletion?.value

        XCTAssertEqual(host.messages("delete").map { $0.object["conversation_id"] as? String }, ["c-old"])
    }

    func testTheAgentTokenIsReadOffTheMainActorWithBackgroundReads() async throws {
        let agentToken = FakeKeyStore()
        agentToken.key = String(repeating: "ab", count: 32)
        let key = AssistantKey(
            store: FakeKeyStore(), backgroundReads: true, openRouterStore: FakeKeyStore(),
            agentTokenStore: agentToken)

        key.setEngine(.luuna)
        XCTAssertFalse(key.canAsk, "not answered synchronously")
        for _ in 0..<200 where !key.canAsk { try await Task.sleep(nanoseconds: 5_000_000) }
        XCTAssertTrue(key.canAsk)

        // A read that finishes after the engine changed back is dropped.
        key.setEngine(.local)
        XCTAssertFalse(key.agentTokenSaved)
        key.setEngine(.luuna)
        key.setEngine(.local)
        for _ in 0..<20 { await Task.yield() }
        XCTAssertFalse(key.agentTokenSaved)
    }
}
