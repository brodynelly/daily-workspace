import AppKit
import CoreGraphics
import SwiftUI

/// Opens the Raycast Notes–style popup editor, a floating window of its own beside the Quick Panel.
@MainActor
enum QuickPanelNotePopup {
    private static var controller: QuickPanelNotePopupController?

    /// Shows `document` in the popup and makes it key. The same document (or another load of the same note or
    /// ticket) just comes forward, keeping what was typed; a different one replaces the open one, after asking to
    /// save when the open one would lose typed text.
    static func present(_ document: QuickPanelNoteDocument) {
        let popup = controller ?? QuickPanelNotePopupController()
        controller = popup
        popup.present(document)
    }

    /// Whether the popup is on screen.
    static var isPresented: Bool { controller?.isPresented ?? false }

    /// For the app's `applicationShouldTerminate`: true when the popup holds typed text that is not stored. The
    /// popup then comes forward asking to save before closing, and the app answers `.terminateCancel`; once the
    /// ask is answered, the next quit goes through.
    static func prepareToQuit() -> Bool { controller?.prepareToQuit() ?? false }
}

/// The popup window: a borderless, rounded, resizable floating panel on the `.hudWindow` glass, above other apps
/// and on every Space like the Quick Panel. It fades in and out (never scales), keeps its frame in memory only and
/// gives focus back to the app that had it when it closes.
@MainActor
final class QuickPanelNotePopupController: NSObject, NSWindowDelegate {
    static let defaultSize = CGSize(width: 620, height: 560)
    static let minimumSize = CGSize(width: 420, height: 300)
    static let fadeDuration: TimeInterval = 0.14

    let panel: QuickPanelWindow
    private(set) var editor: QuickPanelNoteEditor?
    /// The last frame this session (never written to disk).
    private var rememberedFrame: NSRect?
    private var keyMonitor: Any?
    /// Where focus goes back on close: a panel of this app that had it (the Quick Panel), else the app or this
    /// app's own window (the main window) that was in front.
    private var previousApp: NSRunningApplication?
    private weak var previousWindow: NSWindow?
    private weak var previousOwnWindow: NSWindow?
    private var closeGeneration = 0
    private var isClosing = false
    private let titleEditor = QuickPanelNoteFieldEditor.make()

    var isPresented: Bool { panel.isVisible && !isClosing }

    override init() {
        panel = QuickPanelWindow(
            contentRect: NSRect(origin: .zero, size: Self.defaultSize), styleMask: [.borderless, .resizable],
            backing: .buffered, defer: false)
        super.init()
        panel.level = .modalPanel
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isMovableByWindowBackground = true
        panel.hasShadow = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.minSize = Self.minimumSize
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.delegate = self
        panel.onEscape = { [weak self] in self?.editor?.handleEscape() }
    }

    func present(_ document: QuickPanelNoteDocument) {
        if isPresented, let editor {
            bringForward()
            if !Self.isSameDocument(editor.document, document) { editor.requestReplace(with: document) }
            return
        }
        show(document)
    }

    /// The same document, or another load of the same note or ticket (same kind and destination).
    static func isSameDocument(_ open: QuickPanelNoteDocument, _ other: QuickPanelNoteDocument) -> Bool {
        open.id == other.id || (open.kind == other.kind && !open.location.isEmpty && open.location == other.location)
    }

    func prepareToQuit() -> Bool {
        guard isPresented, let editor, editor.askBeforeQuitting() else { return false }
        bringForward()
        return true
    }

    private func show(_ document: QuickPanelNoteDocument) {
        let wasVisible = panel.isVisible
        closeGeneration += 1
        isClosing = false
        if !wasVisible {
            capturePreviousFocus()
            placePanel()
        }
        install(document)
        installKeyMonitor()
        NSApp.activate(ignoringOtherApps: true)
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if !wasVisible { panel.alphaValue = reduceMotion ? 1 : 0 }
        panel.makeKeyAndOrderFront(nil)
        // Through the animator, never a plain assignment, so it also replaces a fade-out still running.
        fade(to: 1, duration: reduceMotion ? 0 : Self.fadeDuration)
        editor?.focusBody(revealCaret: true)
        DispatchQueue.main.async { [weak self] in self?.editor?.focusBody(revealCaret: true) }
    }

    private func bringForward() {
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    /// A fresh editor and SwiftUI root for `document`, so undo history and view state never carry over.
    private func install(_ document: QuickPanelNoteDocument) {
        let editor = QuickPanelNoteEditor(document: document)
        editor.onClose = { [weak self] in self?.close() }
        editor.onReplace = { [weak self] next in self?.show(next) }
        let bounds = NSRect(origin: .zero, size: panel.frame.size)
        let host = NSHostingView(rootView: QuickPanelNotePopupView(editor: editor, document: document))
        host.frame = bounds
        host.autoresizingMask = [.width, .height]
        host.sizingOptions = []
        editor.host = host
        let backdrop: NSView
        if NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency {
            backdrop = NSView(frame: bounds)
            backdrop.wantsLayer = true
            backdrop.layer?.backgroundColor = NSColor(PascalInk.overlayOpaque).cgColor
        } else {
            let glass = NSVisualEffectView(frame: bounds)
            glass.material = .hudWindow
            glass.blendingMode = .behindWindow
            glass.state = .active
            glass.appearance = NSAppearance(named: .darkAqua)
            backdrop = glass
        }
        backdrop.wantsLayer = true
        backdrop.layer?.cornerRadius = PascalMetrics.panelCornerRadius
        backdrop.layer?.cornerCurve = .continuous
        backdrop.layer?.masksToBounds = true
        backdrop.autoresizingMask = [.width, .height]
        backdrop.addSubview(host)
        panel.contentView = backdrop
        panel.invalidateShadow()
        self.editor = editor
    }

    /// The remembered size (or 620 × 560), centred on the screen with the mouse; the remembered position when it
    /// is still on that screen.
    private func placePanel() {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main ?? NSScreen.screens.first
        guard let area = screen?.visibleFrame else { return }
        panel.setFrame(Self.frame(remembered: rememberedFrame, in: area), display: false)
    }

    /// Where the popup opens in `area` (a screen's visible frame), kept inside it.
    static func frame(remembered: NSRect?, in area: NSRect) -> NSRect {
        let size = CGSize(
            width: min(max(remembered?.width ?? defaultSize.width, minimumSize.width), area.width),
            height: min(max(remembered?.height ?? defaultSize.height, minimumSize.height), area.height))
        if let remembered, area.contains(NSRect(origin: remembered.origin, size: size)) {
            return NSRect(origin: remembered.origin, size: size)
        }
        return NSRect(
            x: round(area.midX - size.width / 2), y: round(area.midY - size.height / 2), width: size.width,
            height: size.height)
    }

    /// Fades out, then hides and gives focus back. A `present` during the fade cancels the hide.
    func close() {
        guard panel.isVisible, !isClosing else { return }
        isClosing = true
        rememberedFrame = panel.frame
        closeGeneration += 1
        let generation = closeGeneration
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            finishClose(generation)
        } else {
            fade(to: 0, duration: Self.fadeDuration) { [weak self] in self?.finishClose(generation) }
        }
    }

    private func finishClose(_ generation: Int) {
        guard closeGeneration == generation else { return }
        removeKeyMonitor()
        panel.orderOut(nil)
        panel.alphaValue = 1
        isClosing = false
        editor = nil
        panel.contentView = nil
        restorePreviousFocus()
    }

    private func fade(
        to alpha: CGFloat, duration: TimeInterval, then completion: (@MainActor @Sendable () -> Void)? = nil
    ) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = alpha
        } completionHandler: {
            MainActor.assumeIsolated { completion?() }
        }
    }

    // MARK: Keys

    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let handled = MainActor.assumeIsolated {
                guard let self, event.window === self.panel else { return false }
                guard let editor = self.editor, !self.isClosing else {
                    // Fading out: ⌘S and ⌘W still never reach the app menu's Save Note or Close.
                    let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
                    return flags == .command && ["s", "w"].contains(event.charactersIgnoringModifiers?.lowercased())
                }
                return editor.handleKey(
                    keyCode: event.keyCode, characters: event.charactersIgnoringModifiers ?? "",
                    modifiers: event.modifierFlags)
            }
            return handled ? nil : event
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
    }

    // MARK: Focus

    /// Another app in front gets the focus back. When this app is in front (the Quick Panel hid to open the
    /// popup), a panel of it that still has the key (the Quick Panel) does, else the normal window in front of all
    /// others: this app's own (the main window, when the user came from it) or another app's.
    private func capturePreviousFocus() {
        let own = ProcessInfo.processInfo.processIdentifier
        previousApp = nil
        previousWindow = nil
        previousOwnWindow = nil
        if let front = NSWorkspace.shared.frontmostApplication, front.processIdentifier != own {
            previousApp = front
            return
        }
        if let key = NSApp.keyWindow, key !== panel, key.isVisible, key.level > .normal { previousWindow = key }
        guard let front = Self.frontmostNormalWindow() else { return }
        if front.pid == own {
            previousOwnWindow = NSApp.window(withWindowNumber: front.number)
        } else {
            previousApp = NSRunningApplication(processIdentifier: front.pid)
        }
    }

    /// Failing all of those, the app owning the frontmost normal window on screen now.
    private func restorePreviousFocus() {
        defer {
            previousApp = nil
            previousWindow = nil
            previousOwnWindow = nil
        }
        if let previousWindow, previousWindow.isVisible {
            previousWindow.makeKeyAndOrderFront(nil)
        } else if let previousApp, !previousApp.isTerminated {
            previousApp.activate(options: [])
        } else if let previousOwnWindow, previousOwnWindow.isVisible {
            previousOwnWindow.makeKeyAndOrderFront(nil)
        } else if let front = Self.frontmostNormalWindow(excluding: ProcessInfo.processInfo.processIdentifier) {
            NSRunningApplication(processIdentifier: front.pid)?.activate(options: [])
        }
    }

    /// The frontmost visible normal-level window on screen, this app's or a regular app's (never the popup or the
    /// Quick Panel, which float above that level).
    private static func frontmostNormalWindow(excluding excluded: pid_t? = nil) -> (pid: pid_t, number: Int)? {
        let own = ProcessInfo.processInfo.processIdentifier
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let windows = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else { return nil }
        for window in windows where (window[kCGWindowLayer as String] as? NSNumber)?.intValue == 0 {
            guard let pid = (window[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value, pid != excluded,
                let number = (window[kCGWindowNumber as String] as? NSNumber)?.intValue,
                (window[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1 > 0,
                pid == own || NSRunningApplication(processIdentifier: pid)?.activationPolicy == .regular
            else { continue }
            return (pid, number)
        }
        return nil
    }

    // MARK: NSWindowDelegate

    func windowDidResize(_ notification: Notification) {
        if panel.isVisible, !isClosing { rememberedFrame = panel.frame }
        panel.invalidateShadow()
    }

    func windowDidMove(_ notification: Notification) {
        if panel.isVisible, !isClosing { rememberedFrame = panel.frame }
    }

    /// The title field edits through a field editor with every substitution off, like the body.
    func windowWillReturnFieldEditor(_ sender: NSWindow, to client: Any?) -> Any? {
        client is NSTextField ? titleEditor : nil
    }
}

/// A field editor that types exactly what is pressed: no smart quotes or dashes, replacements, corrections or
/// inline predictions.
@MainActor
enum QuickPanelNoteFieldEditor {
    static func make() -> NSTextView {
        let editor = NSTextView(usingTextLayoutManager: false)
        editor.isFieldEditor = true
        editor.isRichText = false
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.isAutomaticSpellingCorrectionEnabled = false
        editor.isAutomaticLinkDetectionEnabled = false
        editor.isAutomaticDataDetectionEnabled = false
        editor.smartInsertDeleteEnabled = false
        editor.inlinePredictionType = .no
        return editor
    }
}
