import DailyCore
import SwiftUI

/// The Sentinel's findings (docs/SENTINEL.md): holes its detectors found and the model kept, most severe first. Each
/// row's title and cited paths or ids come from the detector; the model's note is labelled as the model's. Useful,
/// Not a hole and Snooze tune what it reports next.
struct TodaySentinelSection: View {
    @EnvironmentObject private var sentinel: SentinelScheduler
    @EnvironmentObject private var preferences: Preferences

    var body: some View {
        let findings = sentinel.visible
        TodaySection("Holes the Sentinel found") {
            Text(activityText)
                .textRole(.caption, lineBox: false)
                .foregroundStyle(Theme.inkMuted)
            Button {
                Task { await sentinel.sweep(reason: .manual) }
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(.quiet)
            .controlSize(.small)
            .disabled(Self.checkNowBlocker(preferences) != nil)
            .help(Self.checkNowBlocker(preferences) ?? "Check now")
            .accessibilityLabel("Check for holes now")
        } content: {
            findingContent(findings)
        }
    }

    /// Why Check now can't run, or nil when it can. A disabled button always says what would enable it.
    static func checkNowBlocker(_ preferences: Preferences) -> String? {
        if !preferences.assistantEnabled { return "Turn on the Assistant in Settings → AI to check now" }
        if !preferences.sentinel.enabled { return "Turn on the Sentinel in Settings → AI → Sentinel to check now" }
        return nil
    }

    private func findingContent(_ findings: [SentinelFinding]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if let error = sentinel.storageError {
                quiet(error)
            } else if sentinel.activity == .off {
                quiet(
                    "The Sentinel is off. Turn on the Assistant in Settings → AI, and the Sentinel in Settings → AI → Sentinel."
                )
            } else if sentinel.ledger.lastSweepAt == nil {
                quiet("The Sentinel has not checked yet.")
            } else if findings.isEmpty {
                quiet(
                    sentinel.unreadAreas.isEmpty
                        ? "Nothing needs you."
                        : "Nothing found in the sources it could read.")
            } else {
                ForEach(Array(findings.prefix(8).enumerated()), id: \.element.id) { index, finding in
                    if index > 0 { Hairline() }
                    SentinelFindingRow(finding: finding)
                }
            }
            if sentinel.activity != .off, !sentinel.unreadAreas.isEmpty { quiet(unreadText) }
            if case .limited(let reason) = sentinel.activity { quiet(reason) }
        }
    }

    private var activityText: String {
        switch sentinel.activity {
        case .off: "Off"
        case .idle, .limited:
            sentinel.ledger.lastSweepAt.map { "Checked \($0.formatted(date: .omitted, time: .shortened))" }
                ?? "Waiting"
        case .sweeping: "Checking…"
        case .judging: "Reviewing…"
        case .hunting: "Hunting…"
        }
    }

    /// Which sources the last check could not read, and why, so they are never taken for "nothing to do".
    private var unreadText: String {
        let parts = sentinel.unreadAreas
            .sorted { $0.key.rawValue < $1.key.rawValue }
            .map { "\(Self.name($0.key)) (\($0.value))" }
        return "Not checked: " + parts.joined(separator: ", ") + "."
    }

    private static func name(_ area: SentinelArea) -> String {
        names[area] ?? area.rawValue
    }

    private static let names: [SentinelArea: String] = [
        .dailyNote: "daily note",
        .inbox: "inbox",
        .calendar: "calendar",
        .runtime: "Luuna runtime",
        .luuna: "Luuna",
        .projects: "projects",
        .commitments: "commitments",
        .tasks: "tasks",
        .reminders: "Reminders",
        .agentSessions: "agent sessions",
        .reviewQueue: "review queue",
    ]

    private func quiet(_ text: String) -> some View {
        Text(text)
            .textRole(.bodySmall, lineBox: false)
            .foregroundStyle(Theme.inkMuted)
            .padding(.vertical, Space.s1)
    }
}

/// One finding: its severity and title, the cited records, the model's note, and the three answers.
private struct SentinelFindingRow: View {
    @EnvironmentObject private var sentinel: SentinelScheduler
    let finding: SentinelFinding

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s1) {
            HStack(alignment: .firstTextBaseline, spacing: Space.s3) {
                Text(verbatim: finding.candidate.title)
                    .textRole(.body, lineBox: false)
                    .foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                StatusBadge(finding.effectiveSeverity.rawValue, tone: tone)
            }
            Text(verbatim: finding.candidate.evidence.map(\.id).joined(separator: " · "))
                .textRole(.caption, lineBox: false)
                .foregroundStyle(Theme.inkMuted)
                .textSelection(.enabled)
                .lineLimit(2)
            if let triage = finding.triage, !triage.why.isEmpty {
                Text(verbatim: "Model note: \(triage.why) \(triage.nextStep)")
                    .textRole(.bodySmall, lineBox: false)
                    .foregroundStyle(Theme.inkBody)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: Space.s2) {
                Button("Useful") { sentinel.record(.useful, for: finding.id) }
                Button("Not a hole") { sentinel.record(.notAHole, for: finding.id) }
                Button("Snooze a day") { sentinel.snooze(finding.id, until: Date().addingTimeInterval(86_400)) }
            }
            .buttonStyle(.quiet)
            .controlSize(.small)
        }
        .padding(.vertical, Space.s2Half)
        .accessibilityElement(children: .contain)
    }

    private var tone: Tone {
        switch finding.effectiveSeverity {
        case .high: .danger
        case .medium: .attention
        case .low: .neutral
        }
    }
}
