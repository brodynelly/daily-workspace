import AppKit

/// Routes shared by the reusable Quick Panel and its workspace actions.
enum QuickPanelRoute: String, CaseIterable, Identifiable {
    case home, agents, sessions, files, projects, workspaces, ssh, tmux, shortcuts, attention, system, monitor, music
    case calendar, daily, usage, board

    var id: Self { self }

    static var visibleRoutes: [Self] { allCases.filter { $0 != .music } }

    var title: String {
        switch self {
        case .home: "Home"
        case .agents: "Agent sessions"
        case .sessions: "Sessions"
        case .files: "Files"
        case .projects: "Projects"
        case .workspaces: "Workspaces"
        case .ssh: "SSH"
        case .tmux: "tmux"
        case .shortcuts: "Keyboard shortcuts"
        case .attention: "Attention"
        case .system: "System"
        case .monitor: "Monitor"
        case .music: "Music"
        case .calendar: "Calendar"
        case .daily: "Daily note"
        case .usage: "Usage"
        case .board: "Board"
        }
    }

    var symbol: String {
        switch self {
        case .home: "square.grid.2x2"
        case .agents: "sparkles.rectangle.stack"
        case .sessions: "terminal"
        case .files: "doc.text"
        case .projects: "folder"
        case .workspaces: "macwindow.on.rectangle"
        case .ssh: "network"
        case .tmux: "rectangle.split.2x1"
        case .shortcuts: "keyboard"
        case .attention: "bell.badge"
        case .system: "gearshape"
        case .monitor: "gauge.with.dots.needle.67percent"
        case .music: "music.note"
        case .calendar: "calendar"
        case .daily: "note.text"
        case .usage: "chart.bar"
        case .board: "rectangle.split.3x1"
        }
    }
}

final class QuickPanelWindow: NSPanel {
    var onEscape: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        onEscape?()
    }
}

struct QuickPanelNavigationEntry {
    let route: QuickPanelRoute
    let shortcutTool: String?
    let workspacePath: String?
    /// The agent session board that was open (`MergedSession.id`), if any.
    var sessionPage: String?
}

extension QuickPanelController {
    func goBack() {
        if aiPopup.isVisible {
            if aiPopup.layer != .chat {
                aiPopup.layer = .chat
            } else {
                toggleAIPopup()
            }
            return
        }
        if attentionPreview != nil {
            attentionPreview = nil
            return
        }
        guard harness.permitsNavigation() else { return }
        focusedPane = "document"
        if !popNavigationHistory() {
            if shortcutTool != nil || workspacePath != nil || sessionPage != nil {
                shortcutTool = nil
                workspacePath = nil
                restoreSessionPage(nil)
            }
        }
        if !query.isEmpty {
            query = ""
        } else {
            updateRows()
        }
    }

    func open(_ section: AppSection) {
        hide(restoreFocus: false)
        openWorkspace?(section)
    }

    func loadCalendar() {
        calendarSnapshot = model?.calendar.todayAgenda()
        updateRows()
    }

    func reloadMusic() {
        guard !musicLoading else { return }
        musicLoading = true
        Task { [weak self] in
            guard let self else { return }
            defer { self.musicLoading = false }
            do {
                try await self.music.load()
                self.updateRows()
            } catch { self.reportError(error.localizedDescription) }
        }
    }

    /// The window size for an Interface Size: `PascalMetrics.panelSize` times its scale, kept 18 pt inside each
    /// edge of the screen's visible frame.
    static func panelSize(for size: QuickPanelInterfaceSize, in visibleFrame: NSRect) -> CGSize {
        let base = PascalMetrics.panelSize
        return CGSize(
            width: round(min(base.width * size.scale, max(1, visibleFrame.width - 36))),
            height: round(min(base.height * size.scale, max(1, visibleFrame.height - 36))))
    }

    func positionPanelOnScreen() {
        let mouse = NSEvent.mouseLocation
        let screen =
            NSScreen.screens.first(where: { $0.frame.contains(mouse) })
            ?? NSScreen.main ?? NSScreen.screens.first
        if let area = screen?.visibleFrame {
            let size = Self.panelSize(for: interfaceSize, in: area)
            var frame = NSRect(
                x: round(area.midX - size.width / 2), y: round(area.midY - size.height / 2),
                width: size.width, height: size.height)
            if currentRoute == .system {
                frame.origin.x = max(area.minX + 12, min(mouse.x - 40, area.maxX - size.width - 12))
                frame.origin.y = area.maxY - size.height - 10
            }
            panel.setFrame(frame, display: false)
            panel.invalidateShadow()
        }
    }

    /// Resizes the panel to the current Interface Size around its centre, staying on its screen.
    func resizePanelForInterfaceSize() {
        let current = panel.frame
        guard let area = (panel.screen ?? NSScreen.main ?? NSScreen.screens.first)?.visibleFrame else { return }
        let size = Self.panelSize(for: interfaceSize, in: area)
        var frame = NSRect(
            x: round(current.midX - size.width / 2), y: round(current.midY - size.height / 2),
            width: size.width, height: size.height)
        if panel.screen != nil {
            frame.origin.x = min(max(frame.minX, area.minX), area.maxX - size.width)
            frame.origin.y = min(max(frame.minY, area.minY), area.maxY - size.height)
        }
        panel.setFrame(frame, display: true)
        panel.invalidateShadow()
    }
}

extension QuickPanelController {
    func dismissAfterKeyLoss(frontmostPID: pid_t?) {
        guard isVisible, !panel.isKeyWindow,
            let frontmostPID, frontmostPID != ProcessInfo.processInfo.processIdentifier
        else { return }
        hide(restoreFocus: false)
    }

    func windowDidResignKey(_ notification: Notification) {
        // Menus and permission dialogs can take key status without leaving this app.
        DispatchQueue.main.async { [weak self] in
            self?.dismissAfterKeyLoss(frontmostPID: NSWorkspace.shared.frontmostApplication?.processIdentifier)
        }
    }
}
