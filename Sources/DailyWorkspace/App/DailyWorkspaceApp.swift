import AppKit
import SwiftUI

@main
struct DailyWorkspaceApp: App {
    @StateObject private var model = AppModel()
    @StateObject private var shortcut = GlobalCaptureShortcut()

    @NSApplicationDelegateAdaptor(WorkspaceAppDelegate.self) private var appDelegate
    @Environment(\.openWindow) private var openWindow

    init() {
        // Before any view resolves a type role; a no-op when the bundle has no Fonts folder (swift run).
        BundledFonts.register()
    }

    var body: some Scene {
        Window("Daily Workspace", id: WindowID.workspace) {
            RootView()
                .workspaceEnvironment(model)
                .environmentObject(shortcut)
                .frame(minWidth: 760, minHeight: 540)
                .onAppear {
                    appDelegate.configure(model: model, shortcut: shortcut, openWindow: openWindow)
                }
        }
        // The native unified toolbar: title, Go to… field, the screen's actions, Ask AI and Capture in one row
        // with the traffic lights. `SnapshotRenderer.toolbarStyle` mirrors this for the screen snapshots.
        .windowToolbarStyle(.unified)
        .defaultSize(width: 1200, height: 780)
        .windowResizability(.contentMinSize)
        .commands {
            WorkspaceCommands(model: model, document: model.document, preferences: model.preferences)
        }

        Window("Capture", id: WindowID.capture) {
            CaptureForm(style: .window)
                .workspaceEnvironment(model)
        }
        .windowResizability(.contentSize)
        .defaultPosition(.center)

        Window("Debug Log", id: WindowID.debugLog) {
            DebugLogView()
                .workspaceEnvironment(model)
                .frame(minWidth: 640, minHeight: 320)
        }
        .defaultSize(width: 960, height: 520)
    }
}
