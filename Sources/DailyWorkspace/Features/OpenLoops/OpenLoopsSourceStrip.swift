import AppKit
import DailyCore
import SwiftUI

/// Every source Open Loops lists, on one line: each source's name, its state in words led by the tone's mark, and
/// at most one action that fixes it. Wraps to one source per line when the column is too narrow.
struct OpenLoopsSourceStrip: View {
    let summaries: [LoopSourceSummary]
    let perform: (LoopSourceSummary.Fix) -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Space.s4) {
                ForEach(summaries) { summary in
                    if summary.id != summaries.first?.id {
                        Divider().frame(height: Metrics.controlSm)
                    }
                    SourceStripItem(summary: summary, perform: perform).fixedSize()
                }
            }
            VStack(alignment: .leading, spacing: Space.s2) {
                ForEach(summaries) { SourceStripItem(summary: $0, perform: perform) }
            }
        }
        .frame(maxWidth: .infinity, minHeight: Metrics.controlMd, alignment: .leading)
        .controlSize(.small)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Sources")
    }
}

/// One source: mark, name, state words, then its one fix. The tooltip and VoiceOver carry the whole story.
private struct SourceStripItem: View {
    let summary: LoopSourceSummary
    let perform: (LoopSourceSummary.Fix) -> Void

    var body: some View {
        HStack(alignment: .center, spacing: Space.s2) {
            HStack(alignment: .firstTextBaseline, spacing: Space.s1Half) {
                ToneMark(tone: summary.tone).alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
                Text(summary.name)
                    .textRole(.label, lineBox: false)
                    .foregroundStyle(Theme.ink)
                Text(summary.state)
                    .textRole(.body, lineBox: false)
                    .foregroundStyle(summary.tone == .neutral ? Theme.inkMuted : summary.tone.foreground)
                    .monospacedDigit()
                    .fixedSize(horizontal: false, vertical: true)
            }
            .help(summary.detail)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(summary.name): \(summary.state)")
            .accessibilityValue(summary.detail)
            if let fix = summary.fix {
                Button(fix.title) { perform(fix) }
                    .buttonStyle(.secondary)
                    .help(fix.help)
            }
        }
    }
}

extension LoopSourceSummary.Fix {
    /// System Settings › Privacy & Security › Automation, where Mail Automation is allowed.
    static let automationPrivacyURL = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")
}
