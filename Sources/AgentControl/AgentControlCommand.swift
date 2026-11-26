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
        let rest = Array(arguments.dropFirst())
        switch command {
        case "hook":
            // Unknown agents still exit 0: a hook must never fail the agent that runs it.
            return HookCommand.run(hookAgent: rest.first ?? "")
        case "event": return HookCommand.run(hookAgent: nil)
        case "scan": return ScanCommand.run(rest)
        case "list": return ReportCommands.list(rest)
        case "usage": return ReportCommands.usage(rest)
        case "doctor": return DoctorCommand.run(rest)
        case "version", "--version":
            print("agentctl \(version) (schema \(AgentStore.schemaVersion))")
            return 0
        default:
            FileHandle.standardError.write(Data(usage.utf8))
            return 64
        }
    }

    static let usage = """
        usage: agentctl <command>
          hook <claude|codex>                called by agent hooks; reads hook JSON on stdin
          event                              called by OpenCode/Pi/omp adapters; reads event JSON on stdin
          scan [--agent NAME]... [--json]    read new agent log bytes into the usage store
          list [--json]                      live sessions with state, location and usage
          usage [--days N] [--json]          tokens and cost by agent and model
          doctor [--json]                    which agents report, store health, spool backlog
          version                            print the version

        """
}
