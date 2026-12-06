import DailyCore
import XCTest

@testable import DailyWorkspace

/// The Luuna engine with OpenRouter selected (amendment A13): `open` names the provider and the OpenRouter model,
/// without Claude-only controls, and a host that predates OpenRouter is refused before anything is sent.
@MainActor
final class LuunaAgentOpenRouterTests: XCTestCase {
    private var host: FakeLuunaAgentHost!
    private var engine: LuunaAgentEngine!
    private let model = "deepseek/deepseek-v4-flash"

    override func setUp() async throws {
        let luunaKeys = FakeKeyStore()
        luunaKeys.fake(LuunaAgentCredentials.tokenAccount).key = String(repeating: "ab", count: 32)
        host = FakeLuunaAgentHost()
        var credentials = LuunaAgentCredentials(keys: luunaKeys)
        credentials.randomBytes = { Data(repeating: 7, count: $0) }
        engine = LuunaAgentEngine(credentials: credentials, locator: FakeAgentSocketLocator(), connector: host)
        engine.runtimeConnection = { LuunaConnection(origin: .standard, token: "runtime-token") }
        engine.makeRequestID = { "req-1" }
    }

    private func makeSession() -> AssistantSession {
        let session = AssistantSession(
            transport: FakeAgentTransport(), keyStore: FakeKeyStore(), context: FakeAssistantContext(),
            configuration: AssistantTestClock.configuration, luunaEngine: engine)
        session.setProvider(.openRouter, model: model)
        var limits = AgentRuntimeLimits()
        limits.engine = .luuna
        session.applyRuntime(limits)
        return session
    }

    private func script(providers: String?) {
        let model = model
        host.respond = { message in
            switch message.type {
            case "hello":
                var line = HostLine.helloOK(message.id, models: #"["claude-opus-5-5","\#(model)"]"#)
                if let providers { line = String(line.dropLast()) + #","providers":\#(providers)}"# }
                return [line]
            case "open": return [HostLine.opened(message.id, "c1")]
            case "submit":
                return [
                    HostLine.accepted(message.id, "t1"), HostLine.turnStarted("c1", "t1"),
                    HostLine.assistant("c1", "t1", [HostLine.text("Done.")], stop: "end_turn"),
                    HostLine.turnFinished("c1", "t1"),
                ]
            default: return []
            }
        }
    }

    func testOpenNamesOpenRouterAndItsModelWithoutClaudeControls() async throws {
        script(providers: #"["anthropic","openrouter"]"#)
        let session = makeSession()
        session.send("Hi")
        await session.waitForCompletion()

        XCTAssertNil(session.error)
        XCTAssertEqual(session.turns.first?.finalAnswer, "Done.")
        let open = try XCTUnwrap(host.messages("open").first?.object)
        XCTAssertEqual(open["provider"] as? String, "openrouter")
        XCTAssertEqual(open["model"] as? String, model)
        XCTAssertNil(open["thinking"], "no Claude-only thinking control")
        XCTAssertNil(open["effort"], "no Claude-only effort control")
        XCTAssertNotNil(open["max_output_tokens"])
    }

    func testAHostWithoutOpenRouterIsRefusedBeforeOpening() async {
        script(providers: nil)
        let session = makeSession()
        session.send("Hi")
        await session.waitForCompletion()

        XCTAssertTrue(session.error?.contains("can't run OpenRouter models") == true, session.error ?? "no error")
        XCTAssertEqual(host.messages.map(\.type), ["hello"], "nothing is opened on a host that would use Anthropic")
        XCTAssertTrue(session.turns.isEmpty)
    }
}
