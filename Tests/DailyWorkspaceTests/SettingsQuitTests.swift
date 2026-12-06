import AppKit
import SwiftUI
import XCTest

@testable import DailyWorkspace

@MainActor
final class SettingsQuitTests: XCTestCase {
    func testSettingsSheetDoesNotBlockTheDelegatesQuitChecks() throws {
        _ = NSApplication.shared
        let workspace = try SnapshotWorkspace(options: SnapshotOptions(), testCase: self)
        workspace.model.navigation.showSettings(tab: .vault)
        let window = NSWindow(
            contentRect: NSRect(x: -30_000, y: -30_000, width: 860, height: 620),
            styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = NSHostingController(rootView: workspace.mainWindow)
        defer {
            if let sheet = window.attachedSheet { window.endSheet(sheet) }
            window.orderOut(nil)
            window.contentViewController = nil
            window.close()
        }
        window.orderFrontRegardless()
        RunLoopSpin.spin(until: { window.attachedSheet != nil }, timeout: 3)
        let sheet = try XCTUnwrap(window.attachedSheet)
        XCTAssertFalse(sheet.preventsApplicationTerminationWhenModal)
        let delegate = WorkspaceAppDelegate()
        delegate.model = workspace.model
        XCTAssertEqual(delegate.applicationShouldTerminate(NSApplication.shared), .terminateNow)
    }

    func testRemovingTheBridgeRestoresTheWindowsTerminationPolicy() {
        _ = NSApplication.shared
        let window = NSWindow()
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.preventsApplicationTerminationWhenModal = true
        let bridge = SheetQuitView()
        window.contentView = NSView()
        window.contentView?.addSubview(bridge)
        XCTAssertFalse(window.preventsApplicationTerminationWhenModal)
        bridge.removeFromSuperview()
        XCTAssertTrue(window.preventsApplicationTerminationWhenModal)
    }
}
