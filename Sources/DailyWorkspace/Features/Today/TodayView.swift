import DailyCore
import SwiftUI

/// Today, the home: the date as the title with the day's counts beside it, then Playroom-coloured cards: the agenda
/// beside what is due, today's note (rendered for reading) beside quick capture, the Luuna projects beside Mail,
/// and the project blockers Luuna reports. Every row keeps its owner's status
/// and source; an unreadable source is said, never shown as "nothing due".
struct TodayView: View {
    var body: some View {
        Page { TodayContent() }
            .screenTitle(AppSection.today.title)
            .screenToolbar()
    }
}

/// The page column's content, apart from `Page` so it can be drawn without a scroll view.
struct TodayContent: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var vaultSession: VaultSession
    @EnvironmentObject private var calendar: CalendarService
    @EnvironmentObject private var openLoops: OpenLoopsStore
    @State private var noteRevision = 0

    private var hasVault: Bool {
        if case .available = vaultSession.state { return true }
        return false
    }

    var body: some View {
        let day = model.today
        TodayHeader(title: Self.title(for: day), stats: stats(day: day)) { model.navigation.section = $0 }
        TodayColumns {
            TodayAgendaSection()
            TodayDueSection(day: day)
        }
        .padding(.top, Space.s2)
        TodayColumns {
            TodayNotePanel(
                location: hasVault ? TodayNoteLocation.current(in: model) : nil, vaultState: vaultSession.state,
                revision: noteRevision)
            TodayCaptureSection { noteRevision += 1 }
        }
        .padding(.top, Space.s2)
        TodayColumns {
            TodayProjectsSection()
            TodayMailSection()
        }
        .padding(.top, Space.s2)
        TodaySentinelSection()
            .padding(.top, Space.s2)
        TodayBlockersSection()
            .padding(.top, Space.s2)
            .task(id: day) { calendar.show(day: Date()) }
    }

    private func stats(day: LocalDay) -> [TodayStat] {
        let events = calendar.status == .authorized ? TodayAgendaSection.events(of: calendar).count : nil
        return TodayDue.stats(from: openLoops, on: day, events: events)
    }

    /// "Thursday, November 12".
    static func title(for day: LocalDay) -> String {
        (day.date() ?? Date()).formatted(.dateTime.weekday(.wide).month(.wide).day())
    }
}
