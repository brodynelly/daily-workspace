import DailyCore
import Foundation

/// The snapshot vault: a disposable copy of `Tests/Fixtures/vault` (excluded folders included, so search and the
/// project reader still skip them) plus realistic hubs, daily notes and Quick Notes. The fixture folder itself is
/// never written.
enum SnapshotVault {
    static let fixtureRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures/vault", isDirectory: true)

    static let dailyFolder = "03-daily"
    static let longNotePath = "01-projects/daily-workspace/notes/toolbar-design.md"
    static let hubPath = "01-projects/daily-workspace/daily-workspace.md"

    /// Copies the fixture vault into `parent/vault` and adds the snapshot notes, dated around `today`.
    static func make(in parent: URL, today: LocalDay, yesterday: LocalDay) throws -> URL {
        let root = parent.appendingPathComponent("vault", isDirectory: true)
        try FileManager.default.copyItem(at: fixtureRoot, to: root)
        for (path, text) in files(today: today, yesterday: yesterday) {
            try write(text, to: root.appendingPathComponent(path))
        }
        for (path, text) in notesFiles {
            try write(text, to: root.appendingPathComponent(path))
        }
        return root
    }

    /// Notes and search fixtures: the nested repository's `.git` marker (git never tracks a nested repository's
    /// `.git`, so the copied fixture lacks it and the exclusion policy would read `01-projects/nested`), a backlink to
    /// the long note, and one from an excluded path that Backlinks must never list.
    private static let notesFiles: [String: String] = [
        "01-projects/nested/.git/HEAD": "ref: refs/heads/main\n",
        "02-areas/personal-development/toolbar-reading.md": """
        # Toolbar reading

        What I read about unified toolbars; the plan lives in [[toolbar-design]].
        """,
        "_private/toolbar-scratch.md": "PRIVATE_BACKLINK_CANARY_DO_NOT_SEND [[toolbar-design]]\n",
    ]

    private static func files(today: LocalDay, yesterday: LocalDay) -> [String: String] {
        [
            ".obsidian/daily-notes.json": #"{"folder":"\#(dailyFolder)","format":"YYYY-MM-DD"}"#,
            "\(dailyFolder)/\(today).md": """
            # \(today)

            ## Plan
            - Land the screen snapshot harness for the native UI overhaul.
            - Read the Atlas indexing tests before editing the mapper.
            - Pick up the toolbar sketch from yesterday.

            ## Log
            - 09:10 Standup moved to 09:30.
            - 11:45 Sketched where the search field sits in a unified toolbar.
            """,
            "\(dailyFolder)/\(yesterday).md": """
            # \(yesterday)

            - Reviewed the overhaul spec with the owner; approved.
            """,
            "02-areas/personal-development/quick-notes.md": """
            # Quick Notes

            - Try the unified compact toolbar on Notes.
            - Sidebar badges only where the count is exact.
            """,
            hubPath: """
            ---
            type: project
            project: daily-workspace
            tags: [app, macos]
            ---
            # Daily Workspace

            One native macOS window over the systems that already own the day: notes, calendar, open loops and \
            project context, each shown with its own source and native status.

            ## Decisions and Unknowns
            - Keep Luuna's meaning rules; replace the web-style shell with native macOS.
            - The Quick Panel keeps its Pascal style and is out of scope.
            - Unknown: whether the unified compact toolbar reads better than unified.

            Local path: `/tmp/snapshot-fixture/daily-workspace`
            """,
            "01-projects/daily-workspace/notes/project-state.md": """
            ---
            type: project-state
            ---
            # Daily Workspace state

            **Current reality:** The shell is a port of a web layout; the overhaul spec is approved.
            **Next executable action:** Render before snapshots, then replace the top bar with a native toolbar.
            """,
            longNotePath: longNote,
            "01-projects/garden-irrigation/garden-irrigation.md": hub(
                "garden-irrigation", "Garden irrigation", tags: "[home]",
                purpose: "Drip lines for the raised beds on a timer, with a rain sensor so the beds are not "
                    + "watered after a storm.",
                decisions: ["Use 1/4 inch drip tubing from the existing spigot.", "Unknown: battery or mains timer."]),
            "01-projects/kitchen-remodel/kitchen-remodel.md": hub(
                "kitchen-remodel", "Kitchen remodel", tags: "[home, budget]",
                purpose: "Replace the counters and the sink and move the dishwasher next to it, within the agreed "
                    + "budget and before the holidays.",
                decisions: ["Quartz counters, not laminate.", "Plumber visit booked before the counters arrive."]),
            "01-projects/reading-list/reading-list.md": hub(
                "reading-list", "Reading list", tags: "[learning]",
                purpose: "Books and papers for the winter, with one short note per finished item.",
                decisions: ["One book at a time.", "Notes go in 03-resources/reading."]),
            "03-resources/swiftui-toolbars.md": """
            # SwiftUI toolbars

            `.toolbar {}` items placed with `.principal`, `.primaryAction` and `.navigation`. The unified style
            merges the title bar and toolbar into one row.
            """,
            "02-areas/health/sleep-log.md": """
            # Sleep log

            - Mon 7h10
            - Tue 6h40
            """,
        ]
    }

    private static func hub(_ slug: String, _ title: String, tags: String, purpose: String, decisions: [String])
        -> String
    {
        """
        ---
        type: project
        project: \(slug)
        tags: \(tags)
        ---
        # \(title)

        \(purpose)

        ## Decisions and Unknowns
        \(decisions.map { "- \($0)" }.joined(separator: "\n"))
        """
    }

    private static let longNote = """
        # Toolbar design

        Notes for replacing the custom 56 pt top bar with the window's own unified toolbar.

        ## What moves into the toolbar
        - The search and jump field, which opens the command palette and shows ⌘K.
        - Each screen's own actions, contributed with `.toolbar {}`.
        - Ask AI (sparkles) and Capture (square and pencil), always last.

        ## What stays in the page
        - Titles only where they add information. Today keeps the date as its title.
        - Empty and permission states sit near where the content would be, with one action.

        ## Open questions
        1. Does the window title follow the open note on Notes, or stay "Notes"?
        2. Should the inspector toggle live in the toolbar or only in the menu?
        3. How much of the vault status line fits under the sidebar at the narrow width?

        ## Checklist from the review
        - [ ] Snapshot every screen in light and dark.
        - [ ] Check the minimum window size.
        - [ ] VoiceOver labels for the toolbar items.

        The previous layout drew the editor over the page header when the window was short, which is the first
        thing the Notes screen needs to fix. Long paragraphs like this one show how the editor wraps text and
        where the readable measure ends on a wide window.
        """
}
