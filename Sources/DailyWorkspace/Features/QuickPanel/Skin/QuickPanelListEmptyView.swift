import SwiftUI

/// A signal a row's status tag carries: the signal colour on its soft ground.
enum QuickPanelRowSignal {
    case attention, running, stale

    /// The signal a native status carries, or `nil` for a neutral one (idle, ended, completed, unknown).
    init?(status: String) {
        switch status.lowercased() {
        case "attention": self = .attention
        case "running", "busy", "active", "working", "streaming": self = .running
        case "stale": self = .stale
        default: return nil
        }
    }

    var tint: Color {
        switch self {
        case .attention: PascalInk.coral
        case .running: PascalInk.cyan
        case .stale: PascalInk.gold
        }
    }

    var ground: Color {
        switch self {
        case .attention: PascalInk.coralSoft
        case .running: PascalInk.cyanSoft
        case .stale: PascalInk.goldSoft
        }
    }
}

/// Raycast's empty view, centred in a list: a light hero symbol, a headline and a quieter message.
struct QuickPanelListEmptyView: View {
    let symbol: String
    let title: String
    var message = ""

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: symbol)
                .panelIcon(.hero)
                .foregroundStyle(PascalInk.tertiary)
                .padding(.bottom, 6)
            Text(title)
                .panelText(.headline)
                .foregroundStyle(PascalInk.primary)
            if !message.isEmpty {
                Text(message)
                    .panelText(.subtitle)
                    .foregroundStyle(PascalInk.secondary)
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: 360)
        .padding(PascalMetrics.edgeInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }
}

extension QuickPanelPascalSkin {
    /// What the list shows when it has no rows. Loading and unavailable sources stay distinct from an empty one:
    /// an inaccessible source is never "nothing to do".
    var listEmptyView: QuickPanelListEmptyView {
        if !controller.query.isEmpty {
            return .init(symbol: "magnifyingglass", title: "No matches", message: "Try a different search.")
        }
        if route == .calendar {
            switch controller.calendarSnapshot {
            case nil: return .init(symbol: "calendar", title: "Loading calendar…", message: "")
            case .access:
                return .init(
                    symbol: "calendar.badge.exclamationmark", title: "Calendar access unavailable",
                    message: "See Preview for its status.")
            case .agenda:
                return .init(symbol: "calendar", title: "No events today", message: "See the next event in Preview.")
            }
        }
        if route == .music {
            if controller.musicLoading {
                return .init(symbol: "music.note", title: "Loading Music library…", message: "")
            }
            if let error = controller.music.errorMessage {
                return .init(symbol: "exclamationmark.triangle", title: "Music unavailable", message: error)
            }
            if controller.music.library == nil {
                return .init(symbol: "exclamationmark.triangle", title: "Music library unavailable", message: "")
            }
            return .init(symbol: "music.note.list", title: "No songs in this playlist", message: "")
        }
        if case .ready = controller.dataProvider.refreshState {
            return .init(symbol: "tray", title: "Nothing here yet", message: "⌘R to refresh.")
        }
        return .init(symbol: "hourglass", title: "Loading source results…", message: "")
    }
}
