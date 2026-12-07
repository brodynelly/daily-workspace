import AppKit
import ApplicationServices
import Combine
import CoreGraphics
import DailyCore
import QuartzCore
import SwiftUI

/// One reusable panel; it does not own workspace stores or start another process.
@MainActor
final class QuickPanelController: NSObject, ObservableObject, NSWindowDelegate {
    @Published var currentRoute: QuickPanelRoute = .home {
        didSet {
            guard currentRoute != oldValue else { return }
            if oldValue == .board { board.invalidatePresentation() }
            if oldValue == .daily { daily.cancelPreview() }
        }
    }
    @Published var rows: [QuickPanelDataRow] = []
    var resultViewportHeight: CGFloat = 0
    var playlistViewportHeight: CGFloat = 0
    @Published var selectedIndex = 0
    @Published var query = "" {
        didSet {
            if currentRoute == .board && query != oldValue { board.reset() }
            updateRows()
        }
    }
    @Published var shortcutTool: String?
    @Published var workspacePath: String? { didSet { if workspacePath != oldValue { workspacePathChanged() } } }
    /// The agent session whose board is open (`MergedSession.id`).
    @Published var sessionPage: String?
    /// The workspace page's tab: Overview (dashboard and actions), Git, or Harness.
    @Published var workspaceTab: QuickPanelWorkspaceTab = .overview
    @Published var attentionPreview: String?
    @Published var focusedPane = "document"
    @Published var searchRequest = 0
    @Published var zoomed = false
    @Published var calendarSnapshot: QuickPanelCalendarSnapshot?
    @Published private(set) var music = QuickPanelMusic()
    @Published var musicLoading = false
    @Published private(set) var attention = QuickPanelAttention()
    private(set) var dataProvider = QuickPanelDataProvider()
    var actions = QuickPanelDataActions()
    var systemActions = QuickPanelSystemActions()
    @Published var workspaceRows: [QuickPanelDataRow] = []
    var model: AppModel?
    private var subscriptions: Set<AnyCancellable> = []
    var navigationHistory: [QuickPanelNavigationEntry] = []
    /// The first key of a pending vim sequence such as `gg` or `dd`.
    var pendingVimPrefix: Character?
    var refreshGeneration = 0
    var attentionIdentities: [String: QuickPanelAttentionIdentity] = [:]
    private var configuration = QuickPanelControlConfiguration()
    var panelFont: String { configuration.font }
    @Published var menuRevision: Int = 0
    @Published var toastMessage: String?
    @Published var toastIsInformational = false
    private(set) var error: String?
    private var toastTask: Task<Void, Never>?
    private var toastGeneration = 0
    var onErrorChange: ((String?) -> Void)?
    var onMusicAction: ((QuickPanelMusicAction) -> Void)?
    var openWorkspace: ((AppSection) -> Void)?
    let palette = QuickPanelCommandPalette()
    let insights = QuickPanelWorkspaceInsights(), monitor = QuickPanelMonitor()
    let aiPopup = QuickPanelAIPopup(), gitHub = QuickPanelGitHub(), harness = QuickPanelHarness()
    let daily = QuickPanelDaily(), agentSessions = QuickPanelAgentSessions(), board = QuickPanelBoard()
    let sessionAttention = QuickPanelSessionAttention()

    var isVisible: Bool { panel.isVisible }
    var canGoBack: Bool {
        aiPopup.isVisible || attentionPreview != nil || shortcutTool != nil
            || workspacePath != nil || sessionPage != nil || !navigationHistory.isEmpty
    }
    /// The search pane stays hidden until `?`, Find or typing asks for it; a live query keeps it on screen.
    var searchVisible: Bool { !zoomed && (focusedPane == "command" || !query.isEmpty) }
    var showsPreview: Bool {
        guard !zoomed else { return false }
        if currentRoute == .calendar || attentionPreview != nil || markdownPreviewPath != nil { return true }
        return currentRoute == .agents && rows.indices.contains(selectedIndex)
            && rows[selectedIndex].nativeRunID != nil
    }
    var clipboardFeedbackEnabled: Bool {
        configuration.clipboardFeedback && model?.preferences.quickPanelClipboardEnabled == true
            && ProcessInfo.processInfo.environment["QAP_INTEGRATIONS"] != "0"
    }

    let panel: QuickPanelWindow
    private var previousApp: NSRunningApplication?
    private var previousWindow: AXUIElement?
    private weak var previousLocalWindow: NSWindow?
    nonisolated(unsafe) private var activationObserver: NSObjectProtocol?
    nonisolated(unsafe) private var accessibilityObserver: NSObjectProtocol?
    nonisolated(unsafe) private var outsideClickMonitor: Any?
    nonisolated(unsafe) private var escapeMonitor: Any?

    convenience init(music: QuickPanelMusic) {
        self.init()
        self.music = music
    }

    override init() {
        panel = QuickPanelWindow(
            contentRect: NSRect(origin: .zero, size: PascalMetrics.panelSize),
            styleMask: [.borderless], backing: .buffered, defer: false
        )
        super.init()
        panel.level = .modalPanel
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .transient]
        panel.isMovableByWindowBackground = true
        panel.hasShadow = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.delegate = self
        panel.onEscape = { [weak self] in self?.escape() }
        installBackground()
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] notification in
            // Read the activated app here so only Sendable values enter the main-actor closure.
            let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            let (processIdentifier, applicationName) = (app?.processIdentifier, app?.localizedName)
            MainActor.assumeIsolated {
                guard let self, let processIdentifier, processIdentifier != ProcessInfo.processInfo.processIdentifier
                else { return }
                if self.configuration.zenMouse,
                    self.configuration.shouldCenterMouse(
                        applicationName: applicationName, accessibilityTrusted: AXIsProcessTrusted()),
                    let screen = NSScreen.main,
                    let point = Self.mouseTarget(
                        position: "center", visibleFrame: screen.visibleFrame,
                        primaryScreenMaxY: NSScreen.screens.first?.frame.maxY ?? screen.frame.maxY)
                {
                    CGWarpMouseCursorPosition(point)
                }
                guard self.isVisible else { return }
                self.hide(restoreFocus: false)
            }
        }
        accessibilityObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.installBackground() }
        }
    }

    deinit {
        if let activationObserver { NSWorkspace.shared.notificationCenter.removeObserver(activationObserver) }
        if let accessibilityObserver { NSWorkspace.shared.notificationCenter.removeObserver(accessibilityObserver) }
        if let outsideClickMonitor { NSEvent.removeMonitor(outsideClickMonitor) }
        if let escapeMonitor { NSEvent.removeMonitor(escapeMonitor) }
    }

    func configure(model: AppModel, configuration: QuickPanelControlConfiguration = .init()) {
        self.model = model
        self.configuration = configuration
        fileSavedChats(from: model)
        let dotfiles = URL(fileURLWithPath: configuration.dotfiles, isDirectory: true)
        dataProvider = QuickPanelDataProvider(dotfiles: dotfiles)
        actions = QuickPanelDataActions(dotfiles: dotfiles)
        attention.stop()
        attention = QuickPanelAttention(
            fileURL: URL(fileURLWithPath: configuration.attentionFile),
            helper: .live(
                script: dotfiles.appendingPathComponent(
                    "kitty/scripts/kitty-opencode-sessions.sh")))
        attention.onNewAttention = { [weak self] _ in
            guard let self, !self.isVisible else { return }
            self.show(.attention)
        }
        music.setVisible(false)
        music =
            configuration.musicFixture.map { path in
                QuickPanelMusic(transport: QuickPanelFixtureTransport(file: URL(fileURLWithPath: path)), preview: true)
            } ?? QuickPanelMusic()
        subscriptions.removeAll()
        dataProvider.$snapshot.dropFirst().sink { [weak self] _ in
            DispatchQueue.main.async { [weak self] in self?.updateRows() }
        }.store(in: &subscriptions)
        model.luunaWork.$runs.dropFirst().sink { [weak self] _ in
            DispatchQueue.main.async { [weak self] in self?.updateRows() }
        }.store(in: &subscriptions)
        model.luunaWork.$selectedRun.dropFirst().sink { [weak self] _ in
            DispatchQueue.main.async { [weak self] in self?.updateRows() }
        }.store(in: &subscriptions)
        model.luunaWork.follower.$events.dropFirst().sink { [weak self] _ in
            DispatchQueue.main.async { [weak self] in self?.updateRows() }
        }.store(in: &subscriptions)
        attention.$rows.dropFirst().sink { [weak self] _ in
            DispatchQueue.main.async { [weak self] in self?.updateRows() }
        }.store(in: &subscriptions)
        attention.$sourceState.dropFirst().sink { [weak self] _ in
            DispatchQueue.main.async { [weak self] in self?.updateRows() }
        }.store(in: &subscriptions)
        music.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async { [weak self] in self?.updateRows() }
        }.store(in: &subscriptions)
        Task { await attention.start() }
        configureSessionAttention()
        installBackground()
        if isVisible { refresh() }
    }
}

extension QuickPanelController {
    func show(_ route: QuickPanelRoute) {
        let wasVisible = isVisible
        navigate(to: route)
        let visibleRoute = currentRoute
        if !wasVisible {
            capturePreviousFocus()
            positionPanelOnScreen()
            outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(
                matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.hide(restoreFocus: false) }
            }
            escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                let handled = MainActor.assumeIsolated {
                    guard let self, self.isVisible, event.window === self.panel else { return false }
                    return self.handleKey(event)
                }
                return handled ? nil : event
            }
            startWatchingSources()
            music.setVisible(visibleRoute == .music)
            refresh()
        } else {
            music.setVisible(visibleRoute == .music)
        }
        if visibleRoute == .calendar { loadCalendar() }
        if visibleRoute == .attention { Task { await attention.refresh() } }
        NSApp.activate(ignoringOtherApps: true)
        if !wasVisible && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            panel.alphaValue = 0
            panel.makeKeyAndOrderFront(nil)
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.14
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().alphaValue = 1
            }
        } else {
            panel.alphaValue = 1
            panel.makeKeyAndOrderFront(nil)
        }
    }

    func toggle(_ route: QuickPanelRoute) {
        if isVisible && currentRoute == route {
            hide(restoreFocus: true)
        } else {
            show(route)
        }
    }

    func hide(restoreFocus: Bool) {
        guard isVisible else { return }
        palette.close()
        dismissToast()
        stopWatchingSources()
        refreshGeneration += 1
        board.invalidatePresentation()
        daily.cancelPreview()
        music.setVisible(false)
        panel.orderOut(nil)
        panel.alphaValue = 1
        if let outsideClickMonitor {
            NSEvent.removeMonitor(outsideClickMonitor)
            self.outsideClickMonitor = nil
        }
        if let escapeMonitor {
            NSEvent.removeMonitor(escapeMonitor)
            self.escapeMonitor = nil
        }
        if restoreFocus {
            if let previousApp, !previousApp.isTerminated {
                previousApp.activate(options: [])
                if let previousWindow { AXUIElementPerformAction(previousWindow, kAXRaiseAction as CFString) }
            } else {
                previousLocalWindow?.makeKeyAndOrderFront(nil)
            }
        }
        previousApp = nil
        previousWindow = nil
        previousLocalWindow = nil
    }

    func showToast(_ message: String, informational: Bool = false) {
        toastIsInformational = informational
        toastTask?.cancel()
        toastGeneration &+= 1
        let generation = toastGeneration
        toastMessage = message
        toastTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled, let self, self.toastGeneration == generation else { return }
            self.toastMessage = nil
            self.toastTask = nil
        }
    }

    func dismissToast() {
        toastTask?.cancel()
        toastTask = nil
        toastGeneration &+= 1
        toastMessage = nil
    }

    func reportError(_ message: String?) {
        error = message
        objectWillChange.send()
        onErrorChange?(message)
    }
}

extension QuickPanelController {
    fileprivate func capturePreviousFocus() {
        let front = NSWorkspace.shared.frontmostApplication
        previousApp = front?.processIdentifier == ProcessInfo.processInfo.processIdentifier ? nil : front
        previousLocalWindow = previousApp == nil ? NSApp.keyWindow : nil
        previousWindow = nil
        if let previousApp, AXIsProcessTrusted() {
            let app = AXUIElementCreateApplication(previousApp.processIdentifier)
            AXUIElementSetMessagingTimeout(app, 0.12)
            var window: CFTypeRef?
            if AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &window) == .success,
                let window, CFGetTypeID(window) == AXUIElementGetTypeID()
            {
                previousWindow = unsafeDowncast(window, to: AXUIElement.self)
            }
        }
    }
}

extension QuickPanelController {
    /// The window's backdrop under the SwiftUI skin: the `.hudWindow` behind-window blur in dark appearance, which
    /// the skin's translucent `PascalInk.overlay` base tints, or the opaque `PascalInk.overlayOpaque` when glass is
    /// off or Reduce Transparency is on. Both are clipped to `PascalMetrics.panelCornerRadius`.
    func installBackground() {
        let bounds = NSRect(origin: .zero, size: panel.frame.size)
        let hosting = NSHostingView(rootView: QuickPanelPascalSkin(controller: self))
        hosting.frame = bounds
        hosting.autoresizingMask = [.width, .height]
        hosting.sizingOptions = []
        let backdrop: NSView
        if configuration.glass, !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency {
            let glass = NSVisualEffectView(frame: bounds)
            glass.material = .hudWindow
            glass.blendingMode = .behindWindow
            glass.state = .active
            glass.isEmphasized = false
            glass.appearance = NSAppearance(named: .darkAqua)
            backdrop = glass
        } else {
            backdrop = NSView(frame: bounds)
            backdrop.wantsLayer = true
            backdrop.layer?.backgroundColor = NSColor(PascalInk.overlayOpaque).cgColor
        }
        backdrop.wantsLayer = true
        backdrop.layer?.cornerRadius = PascalMetrics.panelCornerRadius
        backdrop.layer?.cornerCurve = .continuous
        backdrop.layer?.masksToBounds = true
        backdrop.autoresizingMask = [.width, .height]
        backdrop.addSubview(hosting)
        panel.contentView = backdrop
        panel.invalidateShadow()
    }
}

extension QuickPanelController {
    /// The configured dotfiles checkout, for helpers that run its Kitty scripts.
    var dotfilesDirectory: URL { URL(fileURLWithPath: configuration.dotfiles, isDirectory: true) }
}
