import AppKit
import CoreText
import SwiftUI

/// The Quick Panel's frosted macOS surface: a search-first top bar, the page content and one footer action bar,
/// laid out at `PascalMetrics.panelSize` and scaled by Interface Size times the page's own zoom.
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

    var route: QuickPanelRoute { controller.currentRoute }
    var music: Bool { route == .music }
    var previewTitle: String {
        switch route {
        case .calendar: return "Calendar preview"
        case .agents: return "Run preview"
        default: return "Preview"
        }
    }

    /// Whether the top bar holds the search field; otherwise it shows the page title.
    var showsTopSearch: Bool {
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

    /// Pages whose keys are their own (tabs, composers, boards): the footer shows their key hints instead of
    /// the selected row's actions.
    var showsSubmodeHints: Bool {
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

    /// The content height between the two bars and their hairlines, for a panel of `height` logical points.
    static func bodyHeight(forPanelHeight height: CGFloat) -> CGFloat {
        max(120, height - PascalMetrics.topBarHeight - PascalMetrics.footerHeight - 1)
    }

    var body: some View {
        GeometryReader { geometry in
            let scale = controller.renderScale(for: controller.zoomKey)
            let width = geometry.size.width / scale
            let height = geometry.size.height / scale

            ZStack(alignment: .top) {
                panelBase

                VStack(spacing: 0) {
                    topBar
                    QuickPanelHairline()
                    pageArea(width: width, bodyHeight: Self.bodyHeight(forPanelHeight: height))
                    QuickPanelHairline()
                    footerBar
                }
                .frame(width: width, height: height, alignment: .top)

                if controller.palette.isVisible {
                    ZStack {
                        Ink.scrim
                            .contentShape(Rectangle())
                            .onTapGesture { controller.toggleCommandPalette() }
                            .accessibilityElement()
                            .accessibilityLabel("Close actions")
                            .accessibilityAddTraits(.isButton)
                            .accessibilityAction { controller.toggleCommandPalette() }
                        QuickPanelCommandPaletteOverlay(controller: controller, palette: controller.palette)
                    }
                    .frame(width: width, height: height)
                    .zIndex(40)
                    .transition(.opacity)
                }
            }
            .frame(width: width, height: height)
            .clipShape(RoundedRectangle(cornerRadius: PascalMetrics.panelCornerRadius, style: .continuous))
            // Fade only: an animated scale over a ScrollView leaves its AppKit scroll view a few points scrolled,
            // clipping the first row of the session board and the board's first lane.
            .opacity(appeared ? 1 : 0)
            .scaleEffect(scale, anchor: .topLeading)
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
            .clipped()
            .panelText(.body)
            .environment(\.quickPanelFont, controller.panelFont)
            .foregroundStyle(Ink.primary)
            .animation(reduceMotion ? nil : PascalMetrics.motion, value: pageIdentity)
            .animation(reduceMotion ? nil : PascalMetrics.motion, value: controller.canGoBack)
            .animation(reduceMotion ? nil : PascalMetrics.motion, value: controller.palette.isVisible)
            .animation(reduceMotion ? nil : PascalMetrics.motion, value: controller.showsPreview)
            .animation(reduceMotion ? nil : PascalMetrics.motion, value: controller.zoomed)
            .animation(reduceMotion ? nil : PascalMetrics.motion, value: showsTopSearch)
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

    /// The panel's own surface over the window's behind-window glass: a dark translucent base with a hairline
    /// rim that is lit along the top edge.
    private var panelBase: some View {
        let shape = RoundedRectangle(cornerRadius: PascalMetrics.panelCornerRadius, style: .continuous)
        return
            shape
            .fill(Ink.overlay)
            .overlay(
                shape.strokeBorder(
                    LinearGradient(
                        colors: [Ink.activeRule, Ink.idleRule, Ink.subtleRule],
                        startPoint: .top, endPoint: .bottom),
                    lineWidth: 0.5)
            )
            .accessibilityHidden(true)
    }

    /// The page between the bars, with the toast floating just above the footer.
    private func pageArea(width: CGFloat, bodyHeight: CGFloat) -> some View {
        contentArea(width: width, bodyHeight: bodyHeight)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .id(pageIdentity)
            .transition(reduceMotion ? .identity : .opacity)
            .overlay(alignment: .bottom) {
                if let toast = activeToast {
                    toastPill(text: toast.text, isError: toast.isError)
                        .frame(maxWidth: max(240, width * 0.7))
                        .padding(.bottom, PascalMetrics.cardSpacing)
                        .transition(
                            reduceMotion ? .identity : .move(edge: .bottom).combined(with: .opacity)
                        )
                }
            }
            .zIndex(1)
    }
}

extension QuickPanelPascalSkin {
    // MARK: Content Area

    @ViewBuilder
    private func contentArea(width: CGFloat, bodyHeight: CGFloat) -> some View {
        let inset = PascalMetrics.edgeInset
        if controller.aiPopup.isVisible {
            aiPage(width: width - inset * 2, height: bodyHeight - inset * 2)
                .padding(inset)
        } else if controller.workspacePath != nil {
            QuickPanelWorkspacePageView(controller: controller) { documentTable }
                .padding(inset)
        } else if controller.sessionPage != nil {
            QuickPanelSessionBoardView(controller: controller, sessions: controller.agentSessions) {
                documentTable
            }
            .padding(inset)
        } else if route == .daily {
            QuickPanelDailyView(controller: controller, daily: controller.daily)
                .padding(inset)
        } else if route == .board {
            boardPage.padding(inset)
        } else if route == .monitor {
            VStack(spacing: PascalMetrics.cardSpacing) {
                QuickPanelMonitorView(controller: controller, monitor: controller.monitor)
                    .frame(height: max(180, (bodyHeight - inset * 2) * 0.42))
                pane("Processes", active: controller.focusedPane == "document") {
                    QuickPanelProcessTable(controller: controller, monitor: controller.monitor)
                }
            }
            .padding(inset)
        } else if music && !controller.zoomed {
            musicPage(width: width, bodyHeight: bodyHeight)
        } else {
            listWithDetail(width: width)
        }
    }

    @ViewBuilder
    private var boardPage: some View {
        if let model = controller.model {
            QuickPanelBoardView(
                controller: controller, board: controller.board, work: model.luunaWork,
                luuna: model.luuna, projects: model.projects
            )
        } else {
            pane("Board", active: true) {
                Text("Luuna board is unavailable.")
                    .panelText(.body)
                    .foregroundStyle(Ink.secondary)
            }
        }
    }

    /// Music: the playlists card beside the track list, with the preview card under the tracks when shown.
    private func musicPage(width: CGFloat, bodyHeight: CGFloat) -> some View {
        let inset = PascalMetrics.edgeInset
        let sidebar = round(min(260, width * 0.28))
        let previewHeight = max(110, min(220, bodyHeight * 0.42))
        return HStack(alignment: .top, spacing: PascalMetrics.cardSpacing) {
            pane("Playlists", active: controller.focusedPane == "playlists", showsHeader: true) {
                playlistList
            }
            .frame(width: sidebar)
            .padding(.vertical, inset)
            VStack(spacing: PascalMetrics.cardSpacing) {
                documentTable
                if controller.showsPreview {
                    pane(previewTitle, active: controller.focusedPane == "preview") {
                        ScrollView { preview }
                    }
                    .frame(height: previewHeight)
                    .padding(.bottom, inset)
                    .padding(.trailing, inset - PascalMetrics.listInset)
                }
            }
        }
        .padding(.leading, inset)
        .padding(.trailing, PascalMetrics.listInset)
    }

    /// The result list, with Raycast's detail on the right of a hairline while the selection has a preview.
    /// One list view in both layouts keeps its scroll position when the detail comes and goes.
    private func listWithDetail(width: CGFloat) -> some View {
        let showsDetail = controller.showsPreview
        let listWidth = round(max(300, width * 0.44))
        return HStack(spacing: 0) {
            documentTable
                .padding(.horizontal, PascalMetrics.listInset)
                .frame(maxWidth: showsDetail ? listWidth : .infinity)
            if showsDetail {
                QuickPanelHairline(vertical: true)
                ScrollView {
                    preview
                        .padding(PascalMetrics.edgeInset)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(controller.focusedPane == "preview" ? Ink.pane : .clear)
                .accessibilityLabel(previewTitle)
                .transition(reduceMotion ? .identity : .opacity)
            }
        }
    }

    func pane<Content: View>(
        _ title: String, active: Bool, showsHeader: Bool = false, @ViewBuilder content: () -> Content
    ) -> some View {
        PascalPane(title, active: active, showsHeader: showsHeader, content: content)
    }
}
