import AgentSessionsCore
import Darwin
import Foundation

umask(0o077)
exit(AgentControlCommand.run(Array(CommandLine.arguments.dropFirst())))
