import SwiftUI

/// The line under a local task's or reminder's title, the same on Today and Open Loops: the owner's dates in
/// words ("Due Nov 24"), then " · overdue" or " · today" in its tone with the mark (`LoopTiming`), then other facts
/// such as a reminder's list. Ordinary dates stay quiet; only overdue and today are toned. The source's own date
/// text is the tooltip.
struct LoopMetaLine: View {
    let dates: [String]
    /// `LoopTiming.today` or `.overdue`, from the owner's own dates; nil otherwise.
    var timing: String?
    var extras: [String] = []
    /// The owner's dates as the source wrote them, for the tooltip.
    var sourceDates: [String] = []

    var isEmpty: Bool { dates.isEmpty && timing == nil && extras.isEmpty }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.s1) {
            if !dates.isEmpty {
                Text(verbatim: dates.joined(separator: " · "))
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let timing {
                if !dates.isEmpty { separator }
                let tone = LoopTiming.tone(timing)
                HStack(alignment: .firstTextBaseline, spacing: Space.s1) {
                    ToneMark(tone: tone, size: StatusBadge.markSize)
                        .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
                    Text(verbatim: timing).foregroundStyle(tone.foreground)
                }
                .fixedSize()
            }
            if !extras.isEmpty {
                if !dates.isEmpty || timing != nil { separator }
                Text(verbatim: extras.joined(separator: " · "))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .foregroundStyle(Theme.inkMuted)
        .monospacedDigit()
        .help(sourceDates.joined(separator: "\n"))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: spoken))
    }

    /// What VoiceOver reads: "Due Nov 24, overdue, Personal list".
    var spoken: String {
        (dates + [timing].compactMap { $0 } + extras).joined(separator: ", ")
    }

    private var separator: some View {
        Text(verbatim: "·").accessibilityHidden(true)
    }
}
