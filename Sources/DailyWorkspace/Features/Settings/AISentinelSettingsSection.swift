import DailyCore
import SwiftUI

/// Settings → AI → Sentinel: the background hole-hunt's limits, saved as `sentinel` in `settings.json`. Only a
/// person changes these (no Assistant tool writes settings). The Sentinel never interrupts: findings go out at
/// digest times outside quiet hours.
struct AISentinelSettingsSection: View {
    @EnvironmentObject private var preferences: Preferences
    @EnvironmentObject private var sentinel: SentinelScheduler
    /// The digest times in the order the pickers show them, read when the page opens.
    @State private var digestDraft: [Int] = []

    var body: some View {
        Section {
            SettingsRow(
                "Sentinel",
                description: "While the app is open, check your notes, calendar, tasks and Luuna projects for holes, "
                    + "and have the model review what it finds. It reads only; it never changes anything. "
                    + "Needs the Assistant on."
            ) {
                Toggle("Sentinel", isOn: $preferences.sentinel.enabled).labelsHidden()
            }
            if preferences.sentinel.enabled, !preferences.assistantEnabled {
                SettingsNote(
                    "The Sentinel waits until the Assistant is on (Assistant, above).", systemImage: "info.circle")
            }
            Group {
                SettingsRow("Check every", description: "Minutes between checks. Changes also start one.") {
                    Stepper(value: $preferences.sentinel.sweepMinutes, in: SentinelSettings.sweepRange, step: 10) {
                        Text("\(preferences.sentinel.sweepMinutes) min").font(TextRole.mono.font)
                    }
                }
                SettingsRow("Digest at", description: "When findings are sent as one notification.") {
                    ForEach(digestDraft.indices, id: \.self) { index in
                        timePicker("Digest \(index + 1)", minutes: digestBinding(index))
                    }
                }
                SettingsRow("Quiet hours", description: "Nothing is sent from the first time to the second.") {
                    timePicker("Quiet hours start", minutes: $preferences.sentinel.quietStart)
                    Text("to").foregroundStyle(Theme.inkMuted)
                    timePicker("Quiet hours end", minutes: $preferences.sentinel.quietEnd)
                }
                SettingsRow("Daily hunt at", description: "A deeper check, once a day.") {
                    timePicker("Daily hunt", minutes: $preferences.sentinel.huntTime)
                }
                SettingsRow(
                    "Daily token cap",
                    description: "Most model tokens per day. Past it, findings show without the model's review."
                ) {
                    Stepper(
                        value: $preferences.sentinel.dailyTokenCap, in: SentinelSettings.tokenCapRange, step: 50_000
                    ) {
                        Text(capText).font(TextRole.mono.font)
                    }
                }
            }
            .disabled(!preferences.sentinel.enabled)
            LuunaAgentTokenRow(sentinel: true)
        } header: {
            Text("Sentinel")
        } footer: {
            SectionFooter("Only you change these; the Sentinel can read them but never edit them.")
        }
        .onAppear { digestDraft = preferences.sentinel.digestTimes }
    }

    private var capText: String {
        "\(preferences.sentinel.dailyTokenCap.formatted()) (\(sentinel.tokensUsedToday.formatted()) used)"
    }

    /// A time-of-day picker for a value kept as minutes after midnight.
    private func timePicker(_ label: String, minutes: Binding<Int>) -> some View {
        DatePicker(
            label,
            selection: Binding(
                get: { Self.date(minutes: minutes.wrappedValue) },
                set: { minutes.wrappedValue = Self.minutes(of: $0) }),
            displayedComponents: .hourAndMinute
        )
        .labelsHidden()
        .accessibilityLabel(label)
    }

    /// Each picker edits its own slot of `digestDraft`, so a time moved past another stays in the picker being
    /// edited; the saved setting is sorted (`SentinelSettings.validated`) without reordering the pickers.
    private func digestBinding(_ index: Int) -> Binding<Int> {
        Binding(
            get: { digestDraft.indices.contains(index) ? digestDraft[index] : 0 },
            set: { value in
                guard let updated = Self.editedDigests(digestDraft, at: index, to: value) else { return }
                digestDraft = updated
                preferences.sentinel.digestTimes = updated
            })
    }

    /// `times` with slot `index` set to `value`, or nil when that would repeat another digest's time (two equal
    /// times merge into one when saved, losing a digest).
    static func editedDigests(_ times: [Int], at index: Int, to value: Int) -> [Int]? {
        guard times.indices.contains(index) else { return nil }
        var updated = times
        updated[index] = value
        return Set(updated).count == updated.count ? updated : nil
    }

    /// Today at `minutes` after midnight.
    static func date(minutes: Int, calendar: Calendar = .current, on day: Date = Date()) -> Date {
        calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: day) ?? day
    }

    /// Minutes after midnight of `date`'s time of day.
    static func minutes(of date: Date, calendar: Calendar = .current) -> Int {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }
}
