import AppKit
import CoreText
import SwiftUI

/// The Quick Panel's frosted macOS surface (`frosted_panel.lua`).
/// The main Daily Workspace window keeps its own design system.
@MainActor
struct QuickPanelPascalSkin: View {
    @ObservedObject var controller: QuickPanelController
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @FocusState var searchFocused: Bool
    @State private var appeared = false
    @ObservedObject private var daily: QuickPanelDaily

    init(controller: QuickPanelController) {
        self.controller = controller
        self.daily = controller.daily
    }

    typealias Ink = PascalInk
    typealias Typography = PascalType

    var route: QuickPanelRoute { controller.currentRoute }
    var music: Bool { route == .music }
    var previewTitle: String {
        switch route {
        case .calendar: return "Calendar Preview"
        case .agents: return "Run Preview"
        default: return "Terminal Preview"
        }
    }

    private var showsTopSearchPill: Bool {
        guard !controller.aiPopup.isVisible, !controller.zoomed else { return false }
        if controller.workspacePath != nil && controller.workspaceTab != .overview && !controller.searchVisible {
            return false
        }
        let dailyComposing = daily.isTyping || daily.review != nil
        if route == .daily && dailyComposing && !controller.searchVisible {
            return false
        }
        return true
    }

    private var showsSubmodeHints: Bool {
        controller.aiPopup.isVisible
            || (controller.workspacePath != nil && controller.workspaceTab != .overview)
            || controller.sessionPage != nil
            || (route == .daily && (daily.isTyping || daily.review != nil))
            || route == .board
    }

    private var pageIdentity: String {
        if controller.aiPopup.isVisible { return "ai" }
        return [
            route.rawValue,
            controller.shortcutTool ?? "",
            controller.workspacePath ?? "",
            controller.workspacePath != nil ? controller.workspaceTab.rawValue : "",
            controller.sessionPage ?? "",
        ].joined(separator: "|")
    }

    var body: some View {
        GeometryReader { geometry in
            let scale = controller.zoomScale(for: controller.zoomKey)
            let width = geometry.size.width / scale
            let height = geometry.size.height / scale
            let musicSidebar = music && !controller.zoomed ? round(min(260, width * 0.25)) : 0
            let showsPreview = controller.showsPreview && !controller.aiPopup.isVisible
            let bodyHeight = max(120, height - (showsTopSearchPill ? 108 : 66) - (showsSubmodeHints ? 84 : 56))
            let previewHeight = showsPreview ? max(110, min(220, bodyHeight * 0.42)) : 0

            ZStack(alignment: .top) {
                RoundedRectangle(cornerRadius: PascalMetrics.panelCornerRadius, style: .continuous)
                    .fill(Ink.overlay)
                    .overlay(
                        RoundedRectangle(cornerRadius: PascalMetrics.panelCornerRadius, style: .continuous)
                            .strokeBorder(Ink.idleRule, lineWidth: 0.5)
                    )

                VStack(spacing: 0) {
                    headerBar
                        .padding(.top, 16)
                        .padding(.horizontal, 20)

                    if showsTopSearchPill {
                        searchPill
                            .padding(.top, 12)
                            .padding(.horizontal, 20)
                    }

                    contentArea(
                        width: width, bodyHeight: bodyHeight, musicSidebar: musicSidebar,
                        previewHeight: previewHeight
                    )
                    .id(pageIdentity)
                    .transition(
                        reduceMotion
                            ? .identity
                            : .opacity.combined(with: .scale(scale: 0.985, anchor: .center))
                    )
                    .padding(.top, showsTopSearchPill ? 12 : 10)
                    .padding(.bottom, showsSubmodeHints ? 84 : 56)
                }
                .frame(width: width, height: height, alignment: .top)

                VStack(spacing: 8) {
                    if showsSubmodeHints {
                        ViewThatFits(in: .horizontal) {
                            footer
                            ScrollView(.horizontal, showsIndicators: false) {
                                footer
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(Ink.band))
                        .overlay(Capsule().strokeBorder(Ink.idleRule, lineWidth: 0.5))
                        .transition(reduceMotion ? .identity : .opacity)
                    }
                    modeDock
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 14)
                .frame(width: width, height: height, alignment: .bottom)

                if let toast = activeToast {
                    toastPill(text: toast.text, isError: toast.isError)
                        .padding(.top, 14)
                        .zIndex(30)
                        .transition(
                            reduceMotion
                                ? .identity
                                : .move(edge: .top).combined(with: .opacity)
                        )
                }

                if controller.palette.isVisible {
                    ZStack {
                        Ink.scrim
                            .contentShape(Rectangle())
                            .onTapGesture { controller.toggleCommandPalette() }
                        QuickPanelCommandPaletteOverlay(controller: controller, palette: controller.palette)
                            .padding(20)
                    }
                    .frame(width: width, height: height)
                    .zIndex(40)
                    .transition(
                        reduceMotion
                            ? .identity
                            : .opacity.combined(with: .scale(scale: 0.975, anchor: .center))
                    )
                }
            }
            .frame(width: width, height: height)
            .clipShape(RoundedRectangle(cornerRadius: PascalMetrics.panelCornerRadius, style: .continuous))
            .opacity(appeared ? 1 : 0)
            .scaleEffect(appeared ? 1 : 0.975)
            .scaleEffect(scale, anchor: .topLeading)
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
            .clipped()
            .font(Typography.font(13.5, preferred: controller.panelFont))
            .environment(\.quickPanelFont, controller.panelFont)
            .foregroundStyle(Ink.primary)
            .animation(reduceMotion ? nil : PascalMetrics.motion, value: pageIdentity)
            .animation(reduceMotion ? nil : PascalMetrics.motion, value: controller.canGoBack)
            .animation(reduceMotion ? nil : PascalMetrics.motion, value: controller.palette.isVisible)
            .animation(reduceMotion ? nil : PascalMetrics.motion, value: controller.showsPreview)
            .animation(reduceMotion ? nil : PascalMetrics.motion, value: controller.zoomed)
            .animation(reduceMotion ? nil : PascalMetrics.motion, value: showsTopSearchPill)
            .animation(reduceMotion ? nil : PascalMetrics.motion, value: showsSubmodeHints)
            .animation(reduceMotion ? nil : PascalMetrics.toastMotion, value: activeToast)
            .transaction { transaction in
                if reduceMotion { transaction.disablesAnimations = true }
            }
            .onAppear {
                if reduceMotion {
                    appeared = true
                } else {
                    withAnimation(PascalMetrics.motion) { appeared = true }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Daily Workspace frosted panel, \(route.title)")
        .onChange(of: controller.focusedPane) { _, pane in searchFocused = pane == "command" }
        .onChange(of: controller.searchRequest) { _, _ in searchFocused = true }
        .onChange(of: controller.aiPopup.isVisible) { _, visible in
            if !visible && controller.focusedPane == "command" {
                DispatchQueue.main.async { searchFocused = true }
            }
        }
        .onChange(of: searchFocused) { _, focused in
            if focused && controller.focusedPane != "command" {
                controller.focusedPane = "command"
            }
        }
    }
}

extension QuickPanelPascalSkin {
    // MARK: Content Area

    @ViewBuilder
    private func contentArea(
        width: CGFloat, bodyHeight: CGFloat, musicSidebar: CGFloat, previewHeight: CGFloat
    ) -> some View {
        if controller.aiPopup.isVisible {
            aiPage(width: width - 40, height: bodyHeight)
                .padding(.horizontal, 20)
        } else if controller.workspacePath != nil {
            QuickPanelWorkspacePageView(controller: controller) { documentTable }
                .padding(.horizontal, 20)
        } else if controller.sessionPage != nil {
            QuickPanelSessionBoardView(controller: controller, sessions: controller.agentSessions) {
                documentTable
            }
            .padding(.horizontal, 20)
        } else if route == .daily {
            QuickPanelDailyView(controller: controller, daily: controller.daily)
                .padding(.horizontal, 20)
        } else if route == .board {
            if let model = controller.model {
                QuickPanelBoardView(
                    controller: controller, board: controller.board, work: model.luunaWork,
                    luuna: model.luuna, projects: model.projects
                )
                .padding(.horizontal, 20)
            } else {
                pane("Board", active: true) {
                    Text("Luuna board is unavailable.")
                        .panelFont(14)
                        .foregroundStyle(Ink.empty)
                }
                .padding(.horizontal, 20)
            }
        } else if route == .monitor {
            VStack(spacing: 12) {
                QuickPanelMonitorView(controller: controller, monitor: controller.monitor)
                    .frame(height: max(220, bodyHeight * 0.52))
                pane("Processes", active: controller.focusedPane == "document") {
                    QuickPanelProcessTable(controller: controller, monitor: controller.monitor)
                }
            }
            .padding(.horizontal, 20)
        } else if musicSidebar > 0 {
            HStack(alignment: .top, spacing: 12) {
                pane("Playlists", active: controller.focusedPane == "playlists", showsHeader: true) {
                    playlistList
                }
                .frame(width: musicSidebar)
                VStack(spacing: 12) {
                    documentTable
                    if controller.showsPreview {
                        pane(previewTitle, active: controller.focusedPane == "preview", showsHeader: true) {
                            ScrollView { preview }
                        }
                        .frame(height: previewHeight)
                    }
                }
            }
            .padding(.horizontal, 20)
        } else {
            VStack(spacing: 12) {
                documentTable
                    .padding(.horizontal, 12)
                if controller.showsPreview {
                    pane(previewTitle, active: controller.focusedPane == "preview", showsHeader: true) {
                        ScrollView { preview }
                    }
                    .frame(height: previewHeight)
                    .padding(.horizontal, 20)
                    .transition(reduceMotion ? .identity : .opacity.combined(with: .move(edge: .bottom)))
                }
            }
        }
    }

    func pane<Content: View>(
        _ title: String, active: Bool, showsHeader: Bool = false, @ViewBuilder content: () -> Content
    ) -> some View {
        PascalPane(title, active: active, showsHeader: showsHeader, content: content)
    }
}
