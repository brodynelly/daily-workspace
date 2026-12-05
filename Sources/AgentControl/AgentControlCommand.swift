import AgentSessionsCore
import Foundation

/// `agentctl` entry point.
enum AgentControlCommand {
    static let version = "1.0.0"

    static func run(_ arguments: [String]) -> Int32 {
        guard let command = arguments.first else {
            FileHandle.standardError.write(Data(usage.utf8))
            return 64
        }
        guard let handler = commands[command] else {
            FileHandle.standardError.write(Data(usage.utf8))
            return 64
        }
        return handler(Array(arguments.dropFirst()))
    }

    static let commands: [String: @Sendable ([String]) -> Int32] = [
        // Unknown agents still exit 0: a hook must never fail the agent that runs it.
        "hook": { HookCommand.run(hookAgent: $0.first ?? "") },
        "event": { _ in HookCommand.run(hookAgent: nil) },
        "scan": { ScanCommand.run($0) },
        "list": { ReportCommands.list($0) },
        "usage": { ReportCommands.usage($0) },
        "stats": { StatsCommand.run($0) },
        "doctor": { DoctorCommand.run($0) },
        "install": { InstallCommand.run($0, installing: true) },
        "uninstall": { InstallCommand.run($0, installing: false) },
        "version": { _ in printVersion() },
        "--version": { _ in printVersion() },
    ]

    static func printVersion() -> Int32 {
        print("agentctl \(version) (schema \(AgentStore.schemaVersion))")
        return 0
    }

    static let usage = """
        usage: agentctl <command>
          hook <claude|codex>                called by agent hooks; reads hook JSON on stdin
          event                              called by OpenCode/Pi/omp adapters; reads event JSON on stdin
          scan [--agent NAME]... [--json]    read new agent log bytes into the usage store
          list [--json]                      live sessions with state, location and usage
          usage [--days N] [--json]          tokens and cost by agent and model
          stats <agent>:<session> [--json]   one session's statistics (what the app's board shows)
          doctor [--json]                    which agents report, store health, spool backlog
          install <agent|all> [--apply]      add hooks/adapters; prints the diff, writes only with --apply
          uninstall <agent|all> [--apply]    remove them, restoring the exact pre-install file when unchanged
          version                            print the version

        """
}
