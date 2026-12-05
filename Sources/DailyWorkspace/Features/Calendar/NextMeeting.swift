import AppKit
import Foundation
import SwiftUI

/// The next timed event that has not ended, and its video link when its location holds one.
struct NextMeeting: Equatable {
    let event: AgendaEvent
    let joinURL: URL?

    /// The meeting that is on now or starts next within `horizon`, from `events` (all-day events skipped).
    static func find(in events: [AgendaEvent], now: Date, horizon: TimeInterval = 12 * 60 * 60) -> NextMeeting? {
        events
            .filter { !$0.isAllDay && $0.end > now && $0.start < now.addingTimeInterval(horizon) }
            .min { $0.start < $1.start }
            .map { NextMeeting(event: $0, joinURL: joinURL(in: $0.location)) }
    }

    /// The first https link in `location`, as Zoom, Meet and Teams put it there.
    static func joinURL(in location: String?) -> URL? {
        guard let location, let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        else { return nil }
        let range = NSRange(location.startIndex..., in: location)
        return detector.matches(in: location, range: range).compactMap(\.url).first { $0.scheme == "https" }
    }

    /// "Now", or "in 12 min" / "in 2 h" before it starts.
    func countdown(now: Date) -> String {
        let minutes = Int((event.start.timeIntervalSince(now) / 60).rounded(.up))
        if minutes <= 0 { return "now" }
        return minutes < 60 ? "in \(minutes) min" : "in \(minutes / 60) h"
    }
}

/// The toolbar's next meeting: its title and countdown, and Join (⌘J) when it has a video link.
struct NextMeetingButton: View {
    let meeting: NextMeeting
    let now: Date

    var body: some View {
        if let url = meeting.joinURL {
            Button {
                NSWorkspace.shared.open(url)
            } label: {
                Label("Join \(meeting.event.title) \(meeting.countdown(now: now))", systemImage: "video")
            }
            .help("Open the meeting link (⌘J)")
            .keyboardShortcut("j", modifiers: .command)
        } else {
            Label("\(meeting.event.title) \(meeting.countdown(now: now))", systemImage: "clock")
                .labelStyle(.titleAndIcon)
                .help("Your next meeting")
        }
    }
}
