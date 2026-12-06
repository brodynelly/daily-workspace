import Foundation

/// A runner that can hand a child one secret on stdin.
protocol LuunaInputRunning: Sendable {
    func run(executable: URL, arguments: [String], environment: [String: String], standardInput: Data) async throws
        -> QuickPanelCommandOutput
}

extension QuickPanelCommandRunner: LuunaInputRunning {}

/// Why the OpenRouter key did not reach Luuna. Each case has fixed wording; `lu`'s own output never reaches the UI.
enum LuunaCredentialShareFailure: Error, Equatable, Sendable {
    /// No saved key, or one Luuna's credential store would refuse (it takes visible ASCII without quotes or
    /// backslashes, at most 4 KiB). Nothing started.
    case invalidKey
    /// `~/.local/bin/lu` is missing or not executable.
    case notInstalled
    /// `lu auth set` ran and did not save the key.
    case refused
    /// It could not be started, or did not answer in time.
    case unavailable

    var message: String {
        switch self {
        case .invalidKey: return "This key can't be saved for Luuna. Save a valid OpenRouter key first."
        case .notInstalled: return "Luuna's lu command isn't installed at ~/.local/bin/lu."
        case .refused: return "Luuna didn't save the key. Run lu auth set OPENROUTER_API_KEY in Terminal to see why."
        case .unavailable: return "Luuna's lu command didn't finish. Try again."
        }
    }
}

/// Hands the Assistant's saved OpenRouter key to Luuna, so the Luuna engine runs the same OpenRouter account
/// (owner decision 2026-12-06). Only on an explicit click in Settings → AI. It runs fixed-argv
/// `~/.local/bin/lu auth set OPENROUTER_API_KEY` with the key on stdin, never in argv or the environment; `lu` keeps
/// it in its own Keychain entry (service `luuna`), which its runtime reads at its next start. `lu auth` works
/// offline: it never starts or initializes the runtime, and `LUUNA_NO_AUTO_START=1` is set anyway.
struct LuunaCredentialSharer: Sendable {
    static let arguments = ["auth", "set", "OPENROUTER_API_KEY"]
    static let timeout: TimeInterval = 15
    /// Luuna's own limit for a credential (`luuna-tui` credentials.rs `plain`).
    static let keyLimit = 4096

    private let executable: URL
    private let runner: any LuunaInputRunning

    init(
        executable: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/lu"),
        runner: any LuunaInputRunning = QuickPanelCommandRunner(timeout: LuunaCredentialSharer.timeout)
    ) {
        self.executable = executable
        self.runner = runner
    }

    /// Whether Luuna's credential store would take `key`: visible ASCII without quotes or backslashes, 1–4096 bytes.
    static func isShareable(_ key: String) -> Bool {
        let bytes = Array(key.utf8)
        return !bytes.isEmpty && bytes.count <= keyLimit
            && bytes.allSatisfy { $0 > 0x20 && $0 < 0x7F && $0 != 0x22 && $0 != 0x27 && $0 != 0x5C }
    }

    func shareOpenRouterKey(_ key: String) async throws {
        guard Self.isShareable(key) else { throw LuunaCredentialShareFailure.invalidKey }
        guard executable.isFileURL, executable.path.hasPrefix("/"),
            FileManager.default.isExecutableFile(atPath: executable.path)
        else { throw LuunaCredentialShareFailure.notInstalled }
        let output: QuickPanelCommandOutput
        do {
            output = try await runner.run(
                executable: executable, arguments: Self.arguments, environment: ["LUUNA_NO_AUTO_START": "1"],
                standardInput: Data((key + "\n").utf8))
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw LuunaCredentialShareFailure.unavailable
        }
        guard output.exitStatus == 0 else { throw LuunaCredentialShareFailure.refused }
    }
}
