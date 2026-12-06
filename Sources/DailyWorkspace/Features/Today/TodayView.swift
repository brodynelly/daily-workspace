import DailyCore
import SwiftUI

/// Today's reading column keeps capture close to the date and native source states beside the day's work.
struct TodayView: View {
    var body: some View {
        Page(width: .reading) { TodayContent() }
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
            .padding(.top, Space.s8)
        TodayCaptureSection { noteRevision += 1 }
        TodayLink("Ask AI", accessibilityLabel: "Open Assistant") { model.navigation.section = .assistant }
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.bottom, Space.s4)
        TodayDueSection(day: day)
        TodayNotePanel(
            location: hasVault ? TodayNoteLocation.current(in: model) : nil, vaultState: vaultSession.state,
            revision: noteRevision)
        TodayAgendaSection()
        TodayColumns {
            TodayProjectsSection()
            TodayMailSection()
        }
        .padding(.top, Space.s2)
        TodaySentinelSection()
            .padding(.top, Space.s2)
        TodayBlockersSection()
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
