import DailyCore
import Foundation

@testable import DailyWorkspace

/// Native Luuna projections for the snapshots, decoded from real-shaped `lu … --json` output.
enum SnapshotLuuna {
    /// The runtime's project list: three projects, one of them Daily Workspace.
    static func reader() -> FakeLuunaReader {
        let reader = FakeLuunaReader()
        reader.set("projects", decode([LuunaProjectRecord].self, projects))
        return reader
    }

    static func knowledgeReader() -> FakeLuunaKnowledgeReader {
        let reader = FakeLuunaKnowledgeReader()
        reader.populate()
        return reader
    }

    private static let projects = """
        [{"id":"daily-workspace","name":"Daily Workspace","revision":2,"manifest_hash":"sha256:e22f",
          "updated_at":"2026-12-04T18:50:20Z"},
         {"id":"luuna","name":"luuna","revision":2,"updated_at":"2026-12-05T01:24:44Z"},
         {"id":"realestaterelated-platform","name":"RealEstateRelated-Platform","revision":1}]
        """

    static func workReader() -> FakeLuunaWorkReader {
        let reader = FakeLuunaWorkReader()
        reader.set("homeAll", decode(LuunaHome.self, home))
        reader.set("home", decode(LuunaHome.self, home))
        reader.set("board", decode(LuunaBoard.self, board))
        reader.set("tickets", decode([LuunaTicketRecord].self, tickets))
        reader.set("showTicket", decode(LuunaTicketRecord.self, ticketDetail))
        return reader
    }

    private static func decode<Value: Decodable>(_: Value.Type, _ json: String) -> Result<Value, LuunaReadFailure> {
        Result { try JSONDecoder().decode(Value.self, from: Data(json.utf8)) }.mapError { _ in .undecodable }
    }

    private static let home = """
        {"projects":[{"id":"daily-workspace","name":"Daily Workspace","revision":2,"manifest_hash":"sha256:e22f",
                      "repositories":[{"repository_id":"app","local_path":"/tmp/snapshot-fixture/daily-workspace"}],
                      "tickets":3,"active_workflows":1}],
         "blockers":[{"kind":"ticket_blocked","project_id":"daily-workspace","ticket_id":"tkt_7f3a91c2e4b5",
                      "title":"Native toolbar waits on the snapshot harness","state":"blocked",
                      "detail":"Before images are needed to compare the shell change."}]}
        """

    private static let board = """
        {"columns":[
          {"column":{"id":"backlog","title":"Backlog","description":"Tickets without a plan revision."},
           "cards":[{"column":"backlog","kind":"ticket","project_id":"daily-workspace",
                     "title":"Onboarding on first launch","ticket_id":"tkt_5d4c3b2a1f0e"},
                    {"column":"backlog","kind":"ticket","project_id":"daily-workspace",
                     "title":"Mail as its own screen","ticket_id":"tkt_8e7d6c5b4a3f"}]},
          {"column":{"id":"plan","title":"Discovery / plan"},
           "cards":[{"column":"plan","kind":"ticket","project_id":"daily-workspace",
                     "title":"Replace the custom top bar with a unified toolbar","ticket_id":"tkt_1a2b3c4d5e6f"}]},
          {"column":{"id":"implementation","title":"Implementation"},
           "cards":[{"column":"implementation","kind":"ticket","project_id":"daily-workspace",
                     "title":"Screen snapshot harness","ticket_id":"tkt_7f3a91c2e4b5","run_id":"run_09c8b7a6",
                     "state":"running"}]},
          {"column":{"id":"review","title":"Review"},"cards":[]},
          {"column":{"id":"prs","title":"PRs"},"cards":[]}]}
        """

    /// `lu show-ticket tkt_7f3a91c2e4b5 --json`: the one ticket the scenes open.
    private static let ticketDetail = """
        {"id":"tkt_7f3a91c2e4b5","project_id":"daily-workspace","revision":3,"schema_version":"1",
         "title":"Screen snapshot harness","status":"in_progress","source":"human","priority":1,
         "labels":["ui","tests"],"repository_ids":["app"],
         "intent":"Render every screen in light and dark so design changes are reviewed from images.",
         "acceptance_criteria":["Every screen renders at 1440 and 860 wide","Light and dark for each scene",
                                "Runs only when DW_SNAPSHOT_DIR is set"],
         "created_at":"2026-12-02T15:04:00Z","updated_at":"2026-12-04T22:41:00Z"}
        """

    private static let tickets = """
        [{"id":"tkt_1a2b3c4d5e6f","project_id":"daily-workspace","revision":1,
          "title":"Replace the custom top bar with a unified toolbar","status":"open"},
         {"id":"tkt_7f3a91c2e4b5","project_id":"daily-workspace","revision":3,
          "title":"Screen snapshot harness","status":"in_progress","priority":1,"labels":["ui","tests"]},
         {"id":"tkt_5d4c3b2a1f0e","project_id":"daily-workspace","revision":2,
          "title":"Onboarding on first launch","status":"open","labels":["onboarding"]},
         {"id":"tkt_8e7d6c5b4a3f","project_id":"daily-workspace","revision":1,
          "title":"Mail as its own screen","status":"open","priority":2}]
        """
}

/// A short scripted conversation: two questions, each answered after read-only tool calls, so the transcript has
/// tool-call disclosures and cited sources. The tools run against the snapshot vault and fake calendar.
enum SnapshotConversation {
    static let questions = ["Where did I leave off on Atlas?", "What's on my calendar today?"]

    static func transport(today: LocalDay) -> FakeAgentTransport {
        FakeAgentTransport([
            .success(
                agentResponse(
                    [
                        toolCall(
                            "toolu_snap_1", "read_note",
                            #"{"path":"01-projects/atlas/notes/project-state.md","max_bytes":4000}"#),
                        toolCall("toolu_snap_2", "list_open_loops", #"{"source":"local"}"#),
                    ], stop: "tool_use")),
            .success(
                agentResponse(
                    [
                        .text(
                            """
                            The local index exists and publishing is waiting on review \
                            (01-projects/atlas/notes/project-state.md).

                            **Next step:** inspect the indexing tests before editing the mapper. None of your \
                            open local tasks mention Atlas.
                            """)
                    ], stop: "end_turn")),
            .success(
                agentResponse(
                    [toolCall("toolu_snap_3", "get_agenda", #"{"day":"\#(today)"}"#)], stop: "tool_use")),
            .success(
                agentResponse(
                    [
                        .text(
                            """
                            Three events today:

                            - **Standup**, 9:30 to 9:45 (Work)
                            - **Design review: native toolbar**, 14:00 to 15:00 (Work)
                            - **Dinner with Sam**, 18:30 to 20:00 (Home)
                            """)
                    ], stop: "end_turn")),
        ])
    }
}
