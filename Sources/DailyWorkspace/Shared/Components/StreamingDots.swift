import SwiftUI

/// Three dots that signal work in progress, like a typing indicator: decorative motion, never evidence. Each dot
/// steps its opacity in turn in the muted ink; under Reduce Motion they are still. Hidden from VoiceOver unless
/// `label` is given.
struct StreamingDots: View {
    var label: String?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(label: String? = nil) {
        self.label = label
    }

    static let dotSize: CGFloat = 5
    static let step: TimeInterval = 0.3

    var body: some View {
        Group {
            if reduceMotion {
                dots(phase: nil)
            } else {
                TimelineView(.periodic(from: .now, by: Self.step)) { context in
                    dots(phase: Int(context.date.timeIntervalSinceReferenceDate / Self.step) % 3)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityHidden(label == nil)
        .accessibilityLabel(Text(label ?? ""))
    }

    private func dots(phase: Int?) -> some View {
        HStack(spacing: Space.s1 - 1) {
            ForEach(0..<3, id: \.self) { index in
                Circle()
                    .fill(Theme.inkMuted)
                    .frame(width: Self.dotSize, height: Self.dotSize)
                    .opacity(phase.map { $0 == index ? 1 : 0.35 } ?? 0.6)
            }
        }
        .frame(minHeight: TextRole.body.lineHeightPoints)
    }
}
