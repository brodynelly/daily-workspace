import Foundation

extension QuickPanelController {
    /// Watches the panel's file-backed sources only while it is visible: the shortcut and palette folders,
    /// and agent sessions (`agentctl` change notifications and Claude's session registry).
    func startWatchingSources() {
        dataProvider.startWatching { [weak self] change in
            guard let self else { return }
            switch change {
            case .shortcuts: self.updateRows()
            case .palette: self.installBackground()
            }
        }
        agentSessions.startWatching { [weak self] in self?.updateRows() }
    }

    func stopWatchingSources() {
        dataProvider.stopWatching()
        dataProvider.cancelRefresh()
        agentSessions.stopWatching()
    }
}
