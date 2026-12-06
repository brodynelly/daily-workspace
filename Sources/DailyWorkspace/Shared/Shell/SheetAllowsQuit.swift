import AppKit
import SwiftUI

/// Settings saves changes immediately, so its modal window must not intercept Quit before the delegate's save checks.
struct SheetAllowsQuit: NSViewRepresentable {
    func makeNSView(context: Context) -> SheetQuitView { SheetQuitView() }
    func updateNSView(_ view: SheetQuitView, context: Context) {}
}

@MainActor
final class SheetQuitView: NSView {
    private var previous: Bool?

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if let window, let previous { window.preventsApplicationTerminationWhenModal = previous }
        super.viewWillMove(toWindow: newWindow)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        previous = window?.preventsApplicationTerminationWhenModal
        window?.preventsApplicationTerminationWhenModal = false
    }
}
