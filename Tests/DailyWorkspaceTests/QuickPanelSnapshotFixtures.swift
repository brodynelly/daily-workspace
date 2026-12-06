import Foundation
import XCTest

@testable import AgentSessionsCore
@testable import DailyWorkspace

/// Rows shaped like the owner's real panel: agent sessions across Kitty, Rex and the desktop apps, Kitty sessions with
/// their keys, files, and the bundled shortcut sheets.
@MainActor
enum QuickPanelSnapshotFixtures {
    static let repository = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    static func rows(home: String) -> QuickPanelDataSnapshot {
        let short = { (path: String) in
            path == home ? "~" : path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
        }
        var snapshot = connections()
        // A Kitty agent tab no session claims: shown as not reporting.
        var agent = QuickPanelDataRow(
            id: "agent:31", title: "refactor tokenizer", detail: "~/github/atlas-index", group: "Agents", badge: "OC",
            action: .focusAgent(31))
        agent.path = "\(home)/github/atlas-index"
        snapshot.agents = [agent]
        let sessions = [
            ("daily-workspace", "github/misc/daily-workspace", 3, "^B D", "running"),
            ("luuna", "github/luuna/luuna", 2, "^B L", "attention"),
            ("dotfiles-mac", "github/dotfiles-mac", 1, "^B F", "idle"),
            ("reading-notes", "github/reading-notes", 1, "^B R", ""),
            ("scratch", "", 1, "", ""),
        ]
        snapshot.sessions = sessions.map { name, folder, tabs, keys, status in
            let path = folder.isEmpty ? home : "\(home)/\(folder)"
            let badge = "\(tabs) \(tabs == 1 ? "tab" : "tabs")" + (name == "daily-workspace" ? " · current" : "")
            var row = QuickPanelDataRow(
                id: "session:\(name)", title: name, detail: short(path), group: "Sessions",
                badge: badge, status: status, keys: keys, action: .gotoSession(name))
            row.path = path
            row.remove = .closeSession(name)
            return row
        }
        let files = [
            // A Markdown row never comes first: selecting one reads the file, and these paths are under the real home.
            ("init.lua", "github/dotfiles-mac/nvim/init.lua", "^B N", true),
            ("AGENTS.md", "github/misc/daily-workspace/AGENTS.md", "^B A", true),
            ("kitty.conf", "github/dotfiles-mac/kitty/kitty.conf", "^B K", false),
            ("skhdrc", "github/dotfiles-mac/skhd/skhdrc", "^B S", false),
            ("yabairc", "github/dotfiles-mac/yabai/yabairc", "", false),
            (".zshrc", ".zshrc", "^B Z", false),
        ]
        // Grouped under their folders the way `parseKitty` and `parseTargets` group them.
        snapshot.files = files.map { name, file, keys, open in
            let path = "\(home)/\(file)"
            var row = QuickPanelDataRow(
                id: "file:\(path)", title: name, detail: "", group: "Files", badge: open ? "open" : "",
                keys: keys, action: .openFile(path))
            row.section = short((path as NSString).deletingLastPathComponent)
            row.keywords = short(path)
            return row
        }.groupedBySection()
        let projects = [
            "github/misc/daily-workspace", "github/luuna/luuna", "github/dotfiles-mac", "github/misc/kitty-sessions",
            "github/luuna/luuna-site", "github/misc/sketchybar-config",
        ]
        snapshot.projects = projects.map { folder in
            let path = "\(home)/\(folder)"
            var row = QuickPanelDataRow(
                id: "target:\(path)", title: URL(fileURLWithPath: path).lastPathComponent, detail: "",
                group: "Projects", action: .openTarget(path))
            row.alternate = .workspaceActions(path)
            row.section = short((path as NSString).deletingLastPathComponent)
            row.keywords = short(path)
            return row
        }.groupedBySection()
        snapshot.desktop = [
            QuickPanelDataRow(
                id: "desktop:com.anthropic.claudefordesktop", title: "Open Claude desktop",
                detail: "com.anthropic.claudefordesktop", group: "Desktop apps",
                action: .activateApplication("com.anthropic.claudefordesktop")),
            QuickPanelDataRow(
                id: "desktop:com.openai.codex", title: "Open Codex desktop", detail: "com.openai.codex",
                group: "Desktop apps", action: .activateApplication("com.openai.codex")),
        ]
        // The bundled sheets only; the owner's dotfiles are never read.
        let reader = QuickPanelDataProvider(
            home: URL(fileURLWithPath: home), dotfiles: repository.appendingPathComponent(".no-dotfiles"),
            bundledShortcuts: repository.appendingPathComponent("Resources/Shortcuts"), desktopDiscovery: { [] },
            rexExecutable: nil)
        (snapshot.shortcutTools, snapshot.shortcutEntries) = reader.shortcutRows()
        return snapshot
    }

    private static func connections() -> QuickPanelDataSnapshot {
        var snapshot = QuickPanelDataSnapshot()
        snapshot.ssh = [
            QuickPanelDataRow(
                id: "ssh:build", title: "Build server", detail: "SSH host alias", group: "SSH")
        ]
        snapshot.tmux = [
            QuickPanelDataRow(
                id: "tmux:work", title: "work", detail: "3 windows", group: "tmux")
        ]
        snapshot.workspaces = [
            QuickPanelDataRow(
                id: "workspace:daily", title: "Daily Workspace", detail: "~/github/misc/daily-workspace",
                group: "Workspaces")
        ]
        return snapshot
    }

    static func agentSessions(home: String) -> AgentSessionsSnapshot {
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        func session(
            _ agent: AgentKind, _ id: String, _ state: LiveState, title: String? = nil, folder: String? = nil,
            surface: Surface = .kitty, kitty: UInt64? = nil, reason: String? = nil, model: String = "claude-opus-5-5",
            minutes: Int64 = 60
        ) -> MergedSession {
            var location = SessionLocation()
            location.kittyWindowID = kitty
            return MergedSession(
                agent: agent, sessionID: id, state: state, reason: reason, nativeState: state.rawValue,
                surface: surface, location: location, cwd: folder.map { "\(home)/\($0)" }, model: model, origin: "cli",
                pid: 4242, startedMs: now - minutes * 60_000, lastActivityMs: now - 30_000, stateSource: "registry",
                title: title)
        }
        let sessions = [
            session(
                .claude, "c5a1e2f0", .running, title: "daily-workspace-c5", folder: "github/misc/daily-workspace",
                kitty: 12, model: "claude-opus-5-5", minutes: 95),
            session(
                .claude, "9b7d4c11", .attention, title: "luuna-runtime", folder: "github/luuna/luuna", kitty: 7,
                reason: "permission", model: "claude-opus-5-5", minutes: 40),
            session(
                .codex, "019a7f3e", .idle, title: nil, folder: "github/dotfiles-mac", surface: .rex,
                model: "gpt-5.3-codex", minutes: 210),
            session(
                .claude, "4e2a90bd", .idle, title: "Quick panel redesign", folder: nil, surface: .claudeDesktop,
                model: "claude-opus-5-5", minutes: 18),
            session(
                .opencode, "ses_3f9a", .ended, title: "reading-notes-site", folder: "github/reading-notes", kitty: 21,
                model: "kimi-k2", minutes: 300),
            session(
                .pi, "pi-77c1", .stale, title: nil, folder: "github/garden-planner", surface: .headless,
                model: "claude-sonnet-5", minutes: 520),
        ]
        func usage(_ input: Int64, _ cached: Int64, _ output: Int64, _ usd: Double, estimate: Bool = false)
            -> SessionUsage
        {
            SessionUsage(
                tokens: TokenUsage(input: input, cacheRead: cached, cacheWriteShort: input / 2, output: output),
                knownUSD: usd, hasEstimate: estimate, unpricedResponses: 0)
        }
        return AgentSessionsSnapshot(
            sessions: sessions,
            usage: [
                "claude:c5a1e2f0": usage(182_000, 2_140_000, 41_000, 3.18),
                "claude:9b7d4c11": usage(64_000, 880_000, 12_500, 1.42),
                "codex:019a7f3e": usage(310_000, 1_200_000, 22_000, 0.87, estimate: true),
                "opencode:ses_3f9a": usage(41_000, 0, 9_800, 0.21),
            ], storeStatus: .available, kittyAvailable: true, takenMs: now)
    }

    /// One session's board, shaped like the owner's: Claude Code waiting on a permission prompt in Kitty 107, seven
    /// main-thread responses (442.9K tokens, ~$0.41 with hour-long cache writes, 91.7% cache, 66.3K of 1.0M context)
    /// in three bursts over 23 minutes, two of them active (927 output tokens a minute).
    static func sessionBoard(home: String) -> QuickPanelSessionBoardData {
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        var location = SessionLocation()
        location.kittyWindowID = 107
        let session = MergedSession(
            agent: .claude, sessionID: "c5a1e2f0-3b7d-4e19-9a42-6d0f8b21c7e5", state: .attention, reason: "permission",
            nativeState: "waiting", surface: .kitty, location: location, cwd: "\(home)/github/misc/daily-workspace",
            model: "claude-opus-5-5", origin: "cli", pid: 48_213, startedMs: now - 26 * 60_000,
            lastActivityMs: now - 40_000, stateSource: "registry", title: "daily-workspace-c5")
        // (seconds after the first response, input, cache read, hour-long cache write, output)
        let responses: [[Int64]] = [
            [0, 3, 27_797, 32_000, 210], [25, 1, 59_799, 1_400, 160], [60, 1, 61_199, 1_200, 340],
            [600, 1, 62_399, 1_100, 290], [640, 1, 63_499, 400, 180], [1_360, 0, 63_900, 46, 420],
            [1_380, 0, 65_846, 454, 254],
        ]
        let first = now - 1_420_000
        let records = responses.enumerated().map { index, values in
            UsageRecord(
                agent: .claude, responseKey: "msg_\(index)", sessionID: session.sessionID, model: "claude-opus-5-5",
                timestampMs: first + values[0] * 1000,
                usage: TokenUsage(
                    input: values[1], cacheRead: values[2], cacheWriteLong: values[3], output: values[4]))
        }
        var stored = StoredSession(agent: .claude, sessionID: session.sessionID)
        stored.transcriptPath = "\(home)/.claude/projects/daily-workspace/\(session.sessionID).jsonl"
        let limit = RateLimitSnapshot(
            agent: .claude, limitID: "five_hour", window: "primary", observedMs: now, usedFraction: 0.42,
            windowMinutes: 300, resetsAtMs: now + 2 * 3_600_000, plan: "max")
        return QuickPanelSessionBoardData(
            session: session, stored: stored,
            statistics: SessionStatistics.build(records, contextWindow: 1_000_000, model: "claude-opus-5-5"),
            rateLimits: [limit], transcriptBytes: 1_843_200, takenMs: now)
    }

    static let processes = [
        ("DailyWorkspace", 812, 24.6, 1_210_000), ("kitty", 640, 12.3, 486_000), ("claude", 4242, 9.8, 392_000),
        ("WindowServer", 157, 8.1, 820_000), ("swift-frontend", 9921, 6.4, 1_640_000), ("codex", 5120, 3.2, 210_000),
        ("Zen", 1180, 2.7, 2_310_000), ("sourcekit-lsp", 7731, 1.9, 540_000), ("yabai", 402, 0.6, 38_000),
        ("sketchybar", 418, 0.4, 52_000), ("Music", 2210, 0.2, 164_000), ("skhd", 399, 0.1, 9_000),
    ].map { name, pid, cpu, kilobytes in
        QuickPanelProcess(
            pid: Int32(pid), cpu: cpu, memoryPercent: Double(kilobytes) / 360_000, residentKB: UInt64(kilobytes),
            name: name)
    }

    /// Files with a Markdown note selected. The note is a temporary file listed under a stand-in folder heading, so
    /// the rendered preview never reads the owner's files.
    @MainActor
    static func markdownFile(_ controller: QuickPanelController, _ test: XCTestCase) throws {
        let file = try makeTemporaryVault(test).appendingPathComponent("harness-basics.md")
        try write(markdownNote, to: file)
        var row = QuickPanelDataRow(
            id: "file:\(file.path)", title: "harness-basics.md", detail: "", group: "Files", badge: "open",
            action: .openFile(file.path))
        row.section = "~/Documents/notes"
        var snapshot = controller.dataProvider.snapshot
        snapshot.files = [row] + snapshot.files.filter { !$0.title.hasSuffix(".md") }
        controller.dataProvider.replaceSnapshot(snapshot)
        controller.navigate(to: .files)
    }

    static let markdownNote = """
        ---
        type: note
        tags:
          - harness
        ---

        # Deep Dive: Harness Basics

        A harness is everything around the model: **tools**, *context* and the loop that runs them. Start with \
        [[AGENTS]] and `lu prime`, then ==read the profile==.

        ## Checklist

        - [x] Read the team profile
        - [ ] Map the affected code
          - [ ] Agent rows
          - [ ] Daily composer

        > [!note] Keep it small
        > One owner per file; seed shared interfaces first.

        ```swift
        let panel = QuickPanelWindow()
        panel.makeKeyAndOrderFront(nil)
        ```

        | Layer | Owner |
        | --- | --- |
        | Tickets | Missions |
        | Memory | Atlas |
        """

    static let terminalPreview = """
        ~/github/atlas-index on main
        ❯ opencode
        ● Edit src/tokenizer/split.ts (+18 −6)
        ● Run npm test -- tokenizer

        Permission required: run `npm test -- tokenizer`?
          1. Allow once
          2. Allow always for this session
          3. Deny
        """
}

/// A throwaway Git repository with two weeks of commits (two by an agent), agent configuration (AGENTS.md, CLAUDE.md,
/// `.claude/settings.json`) and staged, modified and untracked work, plus a stand-in home for the harness's global
/// roots. `git` runs with the owner's global and system configuration turned off, so no hook or signing prompt fires.
enum QuickPanelSnapshotRepository {
    static func make(in parent: URL) throws -> URL {
        let root = parent.appendingPathComponent("daily-workspace", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try git(root, ["init", "-q", "-b", "main"])
        let agent = "\n\nCo-Authored-By: Claude <noreply@anthropic.com>"
        let history = [
            (13.0, "Package.swift", "Start the package"), (11, "AGENTS.md", "Add the agent brief"),
            (10, ".claude/settings.json", "Share the Claude Code settings"),
            (10, "CLAUDE.md", "Point Claude at AGENTS.md"),
            (9, "Sources/QuickPanel/Panel.swift", "Add the panel shell"),
            (6, "Sources/QuickPanel/Search.swift", "Search-first top bar" + agent),
            (4, "Sources/QuickPanel/Dock.swift", "Footer action bar with route tabs"),
            (2, "Sources/QuickPanel/Theme.swift", "Type roles" + agent), (0.2, "README.md", "Describe the harness"),
        ]
        for (daysAgo, file, message) in history {
            try write(files[file] ?? "// \(file)\n", to: root.appendingPathComponent(file))
            try git(root, ["add", file])
            try git(root, ["commit", "-q", "-m", message], date: Date().addingTimeInterval(-daysAgo * 86_400))
        }
        try write("// Dock\nstruct Dock {}\n", to: root.appendingPathComponent("Sources/QuickPanel/Dock.swift"))
        try git(root, ["add", "Sources/QuickPanel/Dock.swift"])
        try write("// Theme\nenum Theme {}\n", to: root.appendingPathComponent("Sources/QuickPanel/Theme.swift"))
        try write("Raycast notes\n", to: root.appendingPathComponent("NOTES.md"))
        return root
    }

    /// Global agent configuration under a stand-in home, so the harness never lists the owner's own.
    static func makeHome(in parent: URL) throws -> URL {
        let home = parent.appendingPathComponent("home", isDirectory: true)
        for (file, text) in globalFiles { try write(text, to: home.appendingPathComponent(file)) }
        return home
    }

    private static func write(_ text: String, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    private static let files = [
        "AGENTS.md": """
        # AGENTS.md

        Daily Workspace is a native macOS app. This file is the shared brief for Claude Code and Codex.

        ## Commands

        ```sh
        swift build && swift test
        swiftlint --strict
        ```

        ## Rules

        - The app is an interface, not a task store.
        - Never write to the vault root.

        """,
        "CLAUDE.md": "@AGENTS.md\n",
        ".claude/settings.json": """
        {
          "permissions": {
            "allow": ["Bash(swift build:*)", "Bash(swift test:*)"]
          }
        }

        """,
    ]

    private static let globalFiles = [
        ".claude/CLAUDE.md": "# Global preferences\n\n- Plain English in replies.\n- Run the narrowest test first.\n",
        ".claude/settings.json": "{\n  \"model\": \"opus\",\n  \"theme\": \"dark\"\n}\n",
        ".claude/commands/review.md": "Review the current diff for correctness bugs.\n",
        ".codex/config.toml": "model = \"gpt-5.3-codex\"\napproval_policy = \"on-request\"\n",
    ]

    private static func git(_ directory: URL, _ arguments: [String], date: Date? = nil) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments =
            ["-C", directory.path, "-c", "user.name=Snapshot", "-c", "user.email=snapshot@example.invalid"]
            + ["-c", "commit.gpgsign=false", "-c", "core.hooksPath=/dev/null"] + arguments
        var environment = ProcessInfo.processInfo.environment
        environment["GIT_CONFIG_GLOBAL"] = "/dev/null"
        environment["GIT_CONFIG_NOSYSTEM"] = "1"
        if let date {
            environment["GIT_AUTHOR_DATE"] = "\(Int(date.timeIntervalSince1970)) +0000"
            environment["GIT_COMMITTER_DATE"] = environment["GIT_AUTHOR_DATE"]
        }
        process.environment = environment
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw TestFailure("git \(arguments[0]) failed") }
    }
}
