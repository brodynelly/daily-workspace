import AgentSessionsCore
import Foundation

/// `agentctl install|uninstall <agent|all> [--apply]`. Without `--apply` it only prints the diff it
/// would write. With it, each file's previous bytes are backed up and recorded in the install
/// manifest before the new file replaces it.
enum InstallCommand {
    static func run(_ arguments: [String], installing: Bool) -> Int32 {
        let apply = arguments.contains("--apply")
        guard let agents = agents(arguments.filter { !$0.hasPrefix("--") }) else {
            FileHandle.standardError.write(Data(AgentControlCommand.usage.utf8))
            return 64
        }
        let installer = Installer(paths: AgentPaths.fromEnvironment())
        var failed = false
        var pending = false
        for agent in agents {
            do {
                let change = try installing ? installer.planInstall(agent) : installer.planUninstall(agent)
                guard change.changes else {
                    let state = installing ? "already installed" : "nothing to remove"
                    print("\(agent.rawValue): \(state) — \(change.path.path)")
                    continue
                }
                print("\(agent.rawValue): \(change.path.path)")
                print(change.unifiedDiff(), terminator: "")
                guard apply else {
                    pending = true
                    continue
                }
                try installer.apply(change, installing: installing, nowMs: Clock.nowMilliseconds())
                print("\(agent.rawValue): \(installing ? "installed" : "removed")")
                if let note = change.note { print("  \(note)") }
            } catch {
                failed = true
                FileHandle.standardError.write(Data("\(agent.rawValue): \(error)\n".utf8))
            }
        }
        if pending { print("Dry run: nothing was written. Run again with --apply to write these changes.") }
        return failed ? 1 : 0
    }

    static func agents(_ names: [String]) -> [AgentKind]? {
        guard !names.isEmpty else { return nil }
        if names == ["all"] { return AgentKind.allCases }
        let agents = names.compactMap(AgentKind.init(rawValue:))
        return agents.count == names.count ? agents : nil
    }
}
