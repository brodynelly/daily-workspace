import DailyCore
import SwiftUI

/// Settings → AI → Sentinel: the background hole-hunt's limits, saved as `sentinel` in `settings.json`. Only a
/// person changes these (no Assistant tool writes settings). The Sentinel never interrupts: findings go out at
/// digest times outside quiet hours.
struct AISentinelSettingsSection: View {
    @EnvironmentObject private var preferences: Preferences
    @EnvironmentObject private var sentinel: SentinelScheduler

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
                Text(preferences.sentinel.digestTimes.map(Self.clock).joined(separator: ", "))
                    .font(TextRole.mono.font)
            }
            SettingsRow("Quiet hours", description: "Nothing is sent in this window.") {
                Text("\(Self.clock(preferences.sentinel.quietStart)) to \(Self.clock(preferences.sentinel.quietEnd))")
                    .font(TextRole.mono.font)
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
            SectionFooter(
                "Digest times, quiet hours and the daily hunt time are in settings.json under sentinel. "
                    + "Findings are kept in agent/sentinel.json.")
        }
    }

    private var capText: String {
        "\(preferences.sentinel.dailyTokenCap.formatted()) (\(sentinel.tokensUsedToday.formatted()) used)"
    }

    /// "08:00" for 480.
    static func clock(_ minutes: Int) -> String {
        String(format: "%02d:%02d", minutes / 60, minutes % 60)
    }
}
