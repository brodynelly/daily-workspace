import DailyCore
import SwiftUI

@testable import DailyWorkspace

enum SnapshotSurface {
    case main, debugLog, eventEditor, newEvent, monthPicker, review
}

extension SnapshotWorkspace {
    func window(for surface: SnapshotSurface) -> AnyView {
        switch surface {
        case .main: return AnyView(mainWindow)
        case .debugLog: return AnyView(debugLogWindow)
        case .monthPicker: return AnyView(CalendarMonthRail().workspaceEnvironment(model))
        case .eventEditor, .newEvent:
            return AnyView(
                mainWindow.sheet(isPresented: .constant(true)) {
                    EventEditorView(event: surface == .newEvent ? nil : self.model.calendar.events.first)
                        .workspaceEnvironment(self.model)
                })
        case .review:
            return AnyView(
                mainWindow.sheet(isPresented: .constant(true)) {
                    AgentChangesView(changes: self.model.vaultChanges).workspaceEnvironment(self.model)
                })
        }
    }

    /// The separate Help window, with an isolated log buffer and no file writer.
    var debugLogWindow: some View {
        let buffer = DebugLogBuffer()
        for (level, category, message) in [
            (DebugLogEntry.Level.info, "app", "Workspace opened"),
            (.notice, "vault", "Index read completed: 24 notes"),
            (.error, "calendar", "Source unavailable; last observation retained"),
            (.info, "assistant", "Run finished: 2 tool calls, 1.4 seconds"),
        ] {
            buffer.append(date: Date(), level: level, category: category, message: message)
        }
        let log = DebugLogCenter(buffer: buffer, file: nil)
        log.refresh()
        return DebugLogView().environmentObject(log).environmentObject(model.preferences)
    }

}
