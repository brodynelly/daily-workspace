import SwiftUI

extension View {
    /// Inject the coordinator and every store a view may observe.
    func workspaceEnvironment(_ model: AppModel) -> some View {
        environmentObject(model)
            .environmentObject(model.navigation)
            .environmentObject(model.preferences)
            .environmentObject(model.vaultSession)
            .environmentObject(model.document)
            .environmentObject(model.tasks)
            .environmentObject(model.calendar)
            .environmentObject(model.reminders)
            .environmentObject(model.luuna)
            .environmentObject(model.luunaWork)
            .environmentObject(model.luunaKnowledge)
            .environmentObject(model.openLoops)
            .environmentObject(model.gmail)
            .environmentObject(model.mailSnoozes)
            .environmentObject(model.projects)
            .environmentObject(model.assistant)
            .environmentObject(model.assistantKey)
            .environmentObject(model.restarts)
            .environmentObject(model.feed)
            .environmentObject(model.sentinel)
            .environmentObject(model.debugLog)
    }
}
