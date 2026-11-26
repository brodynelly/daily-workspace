import Foundation

/// Opens a vault note in the Neovim of a named Kitty session (the user's `daily` session): switch to the session
/// with the dotfiles session script, find its Neovim window from `kitty @ ls`, focus it and send `:drop <file>`.
/// `:drop` jumps to the file when it is already open and never abandons unsaved edits.
struct QuickPanelKittyEditor: Sendable {
    typealias Run = @Sendable (URL, [String]) async throws -> String

    static let dailySession = "daily"

    enum Failure: Error, LocalizedError, Equatable {
        case noSocket
        case noEditor(String)

        var errorDescription: String? {
            switch self {
            case .noSocket: "Kitty's remote control socket isn't available."
            case .noEditor(let session):
                "Switched to the \(session) session, but it has no Neovim window to open the note in."
            }
        }
    }

    let dotfiles: URL
    var kitty = URL(fileURLWithPath: "/Applications/kitty.app/Contents/MacOS/kitty")
    var run: Run = { executable, arguments in
        let output = try await QuickPanelCommandRunner(timeout: 10, outputLimit: 8 * 1024 * 1024)
            .run(executable: executable, arguments: arguments)
        guard output.exitStatus == 0 else { throw QuickPanelCommandError.exited(output.exitStatus) }
        return String(bytes: output.stdout, encoding: .utf8) ?? ""
    }
    var pause: @Sendable () async -> Void = { try? await Task.sleep(for: .milliseconds(150)) }

    func open(_ absolutePath: String, session: String = dailySession) async throws {
        let scripts = dotfiles.appendingPathComponent("scripts/macos/mac/misc")
        let socket = try await run(scripts.appendingPathComponent("549-kittyMainSocket.sh"), [])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard socket.hasPrefix("/"), !socket.contains("\n") else { throw Failure.noSocket }
        let remote = ["@", "--to", "unix:\(socket)"]
        _ = try await run(scripts.appendingPathComponent("550-skhdSession.sh"), [session])
        // A session that was not open starts its editor now; give it a moment to appear.
        var window: Int?
        for attempt in 0..<20 {
            if attempt > 0 { await pause() }
            window = Self.editorWindow(in: try await run(kitty, remote + ["ls"]), session: session)
            if window != nil { break }
        }
        guard let window else { throw Failure.noEditor(session) }
        _ = try await run(kitty, remote + ["focus-window", "--match", "id:\(window)"])
        _ = try await run(kitty, remote + ["send-text", "--match", "id:\(window)", Self.dropCommand(absolutePath)])
    }

    /// The first window of `session` running Neovim (the `IS_VIM` user variable or an `nvim` foreground process).
    static func editorWindow(in lsJSON: String, session: String) -> Int? {
        guard let data = lsJSON.data(using: .utf8),
            let osWindows = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]]
        else { return nil }
        let windows = osWindows.flatMap { ($0["tabs"] as? [[String: Any]]) ?? [] }
            .flatMap { ($0["windows"] as? [[String: Any]]) ?? [] }
            .filter { ($0["session_name"] as? String) == session }
        let editor = windows.first { window in
            if (window["user_vars"] as? [String: String])?["IS_VIM"] == "true" { return true }
            let processes = (window["foreground_processes"] as? [[String: Any]]) ?? []
            return processes.contains { process in
                ((process["cmdline"] as? [String])?.first).map { ($0 as NSString).lastPathComponent == "nvim" }
                    ?? false
            }
        }
        return editor?["id"] as? Int
    }

    /// `<Esc>:drop <file><CR>` for `kitty @ send-text`, which applies Python escapes: the file name is escaped
    /// for Vim's command line (`fnameescape`), then every backslash is doubled for Kitty.
    static func dropCommand(_ path: String) -> String {
        var escaped = ""
        for character in path {
            if " \t*?[{`$%#'\"|!<\\".contains(character) { escaped.append("\\") }
            escaped.append(character)
        }
        let forKitty = escaped.replacingOccurrences(of: "\\", with: "\\\\")
        return "\\x1b:drop \(forKitty)\\r"
    }
}
