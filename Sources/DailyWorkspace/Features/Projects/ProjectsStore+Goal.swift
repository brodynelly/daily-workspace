import DailyCore
import Foundation

extension ProjectsStore {
    /// The hub's whole goal, for "Show more" when the reader's length bound cut it. Read-only and off the main
    /// actor: it reads only `hub.path`, a file the scoped reader already admitted, resolved again right before the
    /// read under the same rules as every other vault read (`VaultReadPolicy`: inside the vault, in scope, no
    /// symbolic link and no nested repository on the way), so a file swapped since the scan is not read. Nil when
    /// the vault changed, the path is refused, or the file cannot be read. `hubs` keeps the bounded goal every other
    /// reader (the Assistant) sees.
    func wholeGoal(of hub: ProjectHub) async -> String? {
        guard let root = vaultRoot else { return nil }
        let generation = generation
        let path = hub.path
        let scope = scope
        let goal = await Task.detached(priority: .userInitiated) { () -> String? in
            guard let allowed = try? VaultReadPolicy.resolve(path, root: root, scope: scope),
                let data = try? Data(contentsOf: allowed.url), let text = String(data: data, encoding: .utf8)
            else {
                return nil
            }
            return ProjectHubParser.hub(text: text, path: path, maxPurposeLength: .max).purpose
        }.value
        return generation == self.generation ? goal : nil
    }
}
