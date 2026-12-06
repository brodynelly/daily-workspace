import XCTest

@testable import DailyWorkspace

/// Luuna's built-in `daily-workspace` agent profile (`crates/luuna-agent/src/profile.rs` in the Luuna repo) lists
/// every Assistant tool by name, deny by default, and Luuna refuses the whole `open` when the app offers a tool the
/// profile doesn't list (`tool_not_allowed`). A tool added here without the same change in Luuna breaks every
/// question on the Luuna engine, so this list mirrors the profile and must change only together with it.
final class LuunaAgentProfileParityTests: XCTestCase {
    /// The profile's tools as Luuna lists them on 2026-12-06: ten reads, then six writes.
    private let luunaProfileTools: Set<String> = [
        "get_agenda", "list_projects", "get_project", "list_open_loops", "read_note", "search_notes",
        "get_daily_note", "list_notes", "get_backlinks", "resurface_notes",
        "create_note", "edit_note", "append_to_note", "capture", "add_under_heading", "memory",
    ]

    func testEveryAssistantToolIsInLuunasDailyWorkspaceProfile() {
        let names = Set(AssistantTool.allCases.map(\.rawValue))
        XCTAssertEqual(
            names, luunaProfileTools,
            "Adding or renaming an Assistant tool also needs Luuna's daily-workspace profile updated, or the Luuna "
                + "engine refuses every question. See docs/AGENT-RUNTIME.md › Luuna engine › Profile parity.")
    }
}
