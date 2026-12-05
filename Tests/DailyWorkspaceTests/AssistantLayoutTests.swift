import AppKit
import DailyCore
import SwiftUI
import XCTest

@testable import DailyWorkspace

/// The Assistant chat's presentation rules: which sources show as chips under an answer and what they are
/// called, when an answer offers a note draft, the window subtitle, the composer's model and disclosure lines,
/// and the user-facing names that replaced "restart record". Presentation only: no status, path or save
/// decision changes here.
@MainActor
final class AssistantLayoutTests: XCTestCase {
    private func turn(answer: String, calls: [AssistantToolCall], finalAnswer: String? = nil) -> AssistantTurn {
        AssistantTurn(
            id: UUID(), question: "Where did I leave off?", answer: answer, finalAnswer: finalAnswer ?? answer,
            toolCalls: calls, askedAt: Date(timeIntervalSince1970: 0), fallbackModel: nil)
    }

    private func call(_ name: String, _ citations: [ToolCitation], isError: Bool = false) -> AssistantToolCall {
        AssistantToolCall(
            id: "toolu_\(name)", name: name, arguments: "{}", isError: isError, errorMessage: nil,
            citations: citations)
    }

    private func path(_ value: String) -> ToolCitation { ToolCitation(kind: .path, value: value) }
    private func record(_ value: String) -> ToolCitation { ToolCitation(kind: .record, value: value) }

    // MARK: Source chips

    func testChipsShowEveryPathAndOnlyTheRecordsTheAnswerMentions() {
        let citations = [
            record("event-1"), path("01-projects/atlas/hub.md"), record("local:abc"), path("02-areas/notes.md"),
            path("01-projects/atlas/hub.md"),
        ]
        let chips = AnswerSources.chips(answer: "The proposal is open (local:abc).", citations: citations)
        XCTAssertEqual(
            chips.map(\.citation),
            [record("local:abc"), path("01-projects/atlas/hub.md"), path("02-areas/notes.md")],
            "Mentioned citations first, then the other paths once each; unmentioned records stay in the lookups")
    }

    func testChipsPutThePathsTheAnswerCitesFirst() {
        let citations = [path("02-areas/notes.md"), path("01-projects/atlas/notes/project-state.md")]
        let chips = AnswerSources.chips(
            answer: "Waiting on review (01-projects/atlas/notes/project-state.md).", citations: citations)
        XCTAssertEqual(chips.map(\.name), ["project-state", "notes"])
    }

    func testAnAnswerWithOnlyUnmentionedRecordsHasNoChips() {
        let chips = AnswerSources.chips(
            answer: "Three events today.", citations: [record("event-0"), record("event-1")])
        XCTAssertTrue(chips.isEmpty)
    }

    func testChipNamesDropMarkdownExtensionsAndKeepOtherIdentitiesWhole() {
        XCTAssertEqual(AnswerSources.name(forPath: "01-projects/atlas/hub.md", among: []), "hub")
        XCTAssertEqual(AnswerSources.name(forPath: "01-projects/atlas/Board.MD", among: []), "Board")
        XCTAssertEqual(AnswerSources.name(forPath: "03-resources/diagram.canvas", among: []), "diagram.canvas")
        XCTAssertEqual(AnswerSources.name(forPath: "readme.md", among: []), "readme")
        let record = AnswerSources.chips(
            answer: "See 0f3c9a2e-1b4d-4c5e-8f6a-7b8c9d0e1f2a.",
            citations: [
                self.record("0f3c9a2e-1b4d-4c5e-8f6a-7b8c9d0e1f2a")
            ])
        XCTAssertEqual(record.first?.name, "0f3c9a2e", "A record chip shows ShortId's short form")
        XCTAssertEqual(record.first?.citation.value, "0f3c9a2e-1b4d-4c5e-8f6a-7b8c9d0e1f2a")
    }

    func testChipNamesWithTheSameFileNameShowTheirFolder() {
        let chips = AnswerSources.chips(
            answer: "Both hubs.", citations: [path("01-projects/atlas/hub.md"), path("01-projects/beacon/hub.md")])
        XCTAssertEqual(chips.map(\.name), ["atlas/hub", "beacon/hub"])
        XCTAssertEqual(chips.map(\.citation.value), ["01-projects/atlas/hub.md", "01-projects/beacon/hub.md"])
    }

    // MARK: Note draft

    func testOnlyAnAnswerThatReadAMarkdownNoteOffersANoteDraft() {
        let calendar = turn(answer: "Three events today.", calls: [call("get_agenda", [record("event-1")])])
        XCTAssertNil(AssistantNoteDraft.from(calendar), "No note read: the More menu is not shown")

        let canvas = turn(answer: "A diagram.", calls: [call("read_note", [path("03-resources/map.canvas")])])
        XCTAssertNil(AssistantNoteDraft.from(canvas))

        let atlas = turn(
            answer: "Working…\n\nWaiting on review.",
            calls: [
                call("read_note", [path("01-projects/atlas/notes/project-state.md")]),
                call("list_open_loops", [record("local:abc")]),
            ], finalAnswer: "Waiting on review.")
        let draft = AssistantNoteDraft.from(atlas)
        XCTAssertEqual(draft?.paths, ["01-projects/atlas/notes/project-state.md"])
        XCTAssertEqual(
            draft?.text, "Waiting on review.\n\nSources:\n- 01-projects/atlas/notes/project-state.md",
            "The draft is the final answer and its note sources, as before")
    }

    // MARK: Window and composer text

    func testSubtitleCountsTheQuestionsAndIsEmptyWithoutThem() {
        XCTAssertNil(AssistantView.subtitle(questions: 0))
        XCTAssertEqual(AssistantView.subtitle(questions: 1), "1 question")
        XCTAssertEqual(AssistantView.subtitle(questions: 3), "3 questions")
    }

    func testComposerNamesTheSelectedModelOrTheProvidersDefault() {
        let preferences = Preferences(store: InMemorySettings())
        preferences.assistantProvider = .anthropic
        preferences.assistantModel = "  "
        XCTAssertEqual(AssistantComposer.modelName(preferences), AssistantSession.defaultModel)
        preferences.assistantModel = "claude-sonnet-test"
        XCTAssertEqual(AssistantComposer.modelName(preferences), "claude-sonnet-test")
        preferences.assistantProvider = .openRouter
        preferences.openRouterModel = ""
        XCTAssertEqual(AssistantComposer.modelName(preferences), WorkspaceSettings.defaultOpenRouterModel)
    }

    func testComposerDisclosureNamesWhereQuestionsGo() {
        XCTAssertEqual(
            AssistantComposer.disclosure(for: .anthropic),
            "Questions and the sources read to answer them are sent to Anthropic.")
        XCTAssertEqual(
            AssistantComposer.disclosure(for: .openRouter),
            "Questions and the sources read to answer them are sent to OpenRouter and its selected model provider.")
        XCTAssertEqual(AssistantComposer.shortDisclosure(for: .anthropic), "Sent to Anthropic")
        XCTAssertTrue(AssistantComposer.shortDisclosure(for: .openRouter).contains("model provider"))
    }

    func testComposerMeasuresAtLeastOneLineAndCountsATrailingNewLine() {
        XCTAssertEqual(AssistantComposer.measured(""), " ")
        XCTAssertEqual(AssistantComposer.measured("Hi"), "Hi")
        XCTAssertEqual(AssistantComposer.measured("Hi\n"), "Hi\n ")
        XCTAssertFalse(AssistantComposer.overflows("One line"))
        XCTAssertTrue(AssistantComposer.overflows(String(repeating: "line\n", count: AssistantComposer.maxLines)))
    }

    func testWhereYouLeftOffReplacesRestartRecordInTheUI() {
        XCTAssertEqual(RestartPanelContent.title, "Where you left off")
    }

    // MARK: Rendering

    /// The chat, its details inspector and the AI inspector lay out with a conversation, in both appearances,
    /// at the inspector's narrowest width.
    func testChatAndInspectorsRenderAConversation() throws {
        let workspace = try SnapshotWorkspace(options: SnapshotOptions(assistantConnected: true), testCase: self)
        workspace.go(.assistant)
        for question in SnapshotConversation.questions { workspace.ask(question) }
        XCTAssertEqual(workspace.model.assistant.turns.count, 2)

        let views: [(AnyView, CGSize)] = [
            (AnyView(AssistantView()), CGSize(width: 900, height: 620)),
            (AnyView(AssistantDetailsInspector()), CGSize(width: Metrics.inspectorMinWidth, height: 620)),
            (AnyView(AssistantInspector()), CGSize(width: Metrics.inspectorMinWidth, height: 620)),
        ]
        for (view, size) in views {
            for appearance in [NSAppearance.Name.aqua, .darkAqua] {
                let host = NSHostingView(rootView: view.workspaceEnvironment(workspace.model))
                host.appearance = NSAppearance(named: appearance)
                host.frame = CGRect(origin: .zero, size: size)
                host.layoutSubtreeIfNeeded()
                XCTAssertEqual(host.frame.size, size)
                XCTAssertGreaterThan(host.fittingSize.height, 0)
            }
        }
    }
}
