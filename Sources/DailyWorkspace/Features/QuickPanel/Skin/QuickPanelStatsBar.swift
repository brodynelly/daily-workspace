import SwiftUI

/// Compact frosted status pills placed in the top-right header beside the close button.
@MainActor
struct QuickPanelStatsBar: View {
    @ObservedObject var controller: QuickPanelController
    @ObservedObject var attention: QuickPanelAttention
    private typealias Ink = QuickPanelPascalSkin.Ink

    private var route: QuickPanelRoute { controller.currentRoute }

    private var waitingCount: Int {
        max(attention.rows.count, controller.sessionAttention.sessions.count)
    }

    var body: some View {
        HStack(spacing: 8) {
            if let track = controller.music.status?.track, !track.name.isEmpty {
                Button {
                    if controller.aiPopup.isVisible { controller.toggleAIPopup() }
                    controller.navigate(to: .music)
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "music.note")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(Ink.cyan)
                        Text(track.artist.isEmpty ? track.name : "\(track.name) — \(track.artist)")
                            .panelFont(11.5, weight: .medium)
                            .foregroundStyle(Ink.footer)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 8)
                    .frame(height: 22)
                    .background(Capsule().fill(Ink.pane))
                    .overlay(Capsule().strokeBorder(Ink.subtleRule, lineWidth: 0.5))
                }
                .buttonStyle(.plain)
                .frame(maxWidth: 220)
                .help("Open Music")
            }

            if controller.model?.assistant.isStreaming == true {
                Button {
                    if !controller.aiPopup.isVisible { controller.toggleAIPopup() }
                } label: {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(Ink.cyan)
                            .frame(width: 6, height: 6)
                        Text("AI answering")
                            .panelFont(11.5, weight: .medium)
                            .foregroundStyle(Ink.primary)
                    }
                    .padding(.horizontal, 8)
                    .frame(height: 22)
                    .background(Capsule().fill(Ink.pane))
                    .overlay(Capsule().strokeBorder(Ink.subtleRule, lineWidth: 0.5))
                }
                .buttonStyle(.plain)
                .help("Open AI Chat")
            }

            if waitingCount > 0 && route != .attention {
                Button {
                    if controller.aiPopup.isVisible { controller.toggleAIPopup() }
                    controller.navigate(to: .attention)
                } label: {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(Ink.coral)
                            .shadow(color: Ink.coral.opacity(0.75), radius: 3)
                            .frame(width: 6, height: 6)
                        Text("\(waitingCount) waiting")
                            .panelFont(11.5, weight: .medium)
                            .foregroundStyle(Ink.coral)
                    }
                    .padding(.horizontal, 8)
                    .frame(height: 22)
                    .background(Capsule().fill(Ink.coral.opacity(0.12)))
                    .overlay(Capsule().strokeBorder(Ink.coral.opacity(0.25), lineWidth: 0.5))
                }
                .buttonStyle(.plain)
                .help("Open Attention")
            }

            if !controller.aiPopup.isVisible {
                if let board = controller.boardStat {
                    QuickPanelBadgePill(text: "\(board.count) \(board.unit)")
                } else if route != .monitor {
                    QuickPanelBadgePill(
                        text: "\(controller.rows.count) \(controller.rows.count == 1 ? "item" : "items")")
                }
            }

            Button {
                if controller.aiPopup.isVisible {
                    controller.aiPopup.show(.actions)
                } else {
                    controller.toggleCommandPalette()
                }
            } label: {
                QuickPanelKeyCaps(keys: "⌘K")
            }
            .buttonStyle(.plain)
            .help(controller.aiPopup.isVisible ? "Actions (⌘K)" : "Commands (⌘K)")
        }
        .lineLimit(1)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Panel status")
    }
}
