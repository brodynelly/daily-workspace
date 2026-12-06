import SwiftUI

/// The one status chip: the source's own status text, verbatim, in a Playground pill on the tone's soft ground,
/// outlined in the tone's colour, with its shape mark (colour, mark and words, so colour is never the only
/// signal). Never transforms case and never adds words. Untoned, it is a plain pill on the strong fill with a
/// quiet edge. It never animates.
struct StatusBadge: View {
    let text: String
    var tone: Tone?

    init(_ text: String, tone: Tone?) {
        self.text = text
        self.tone = tone
    }

    /// The mark inside a badge, a step smaller than a free-standing mark so it sits on the 11 pt text.
    static let markSize: CGFloat = 7
    /// A badge's (and a tag's) height.
    static let height: CGFloat = 18
    /// The pill's outline.
    static let edgeWidth: CGFloat = 1.5

    var body: some View {
        HStack(spacing: Space.s1) {
            if let tone { ToneMark(tone: tone, size: Self.markSize) }
            Text(verbatim: text)
                .textRole(.overline, lineBox: false)
                .monospacedDigit()
                .textCase(nil)
                .lineLimit(1)
                .fixedSize()
        }
        .foregroundStyle(tone?.foreground ?? Theme.inkBody)
        .padding(.horizontal, Space.s2)
        .frame(minHeight: Self.height)
        .background(Capsule().fill(tone?.background ?? Theme.fillStrong))
        .overlay(Capsule().strokeBorder(tone?.markColor ?? Theme.borderStrong, lineWidth: Self.edgeWidth))
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: text))
    }
}

/// A static descriptor chip ("project:alpha", "Local", "read-only"): a dashed outline, untoned, quieter than a
/// status.
struct Tag: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(verbatim: text)
            .textRole(.caption, lineBox: false)
            .textCase(nil)
            .lineLimit(1)
            .fixedSize()
            .foregroundStyle(Theme.inkBody)
            .padding(.horizontal, Space.s2)
            .frame(minHeight: StatusBadge.height)
            .overlay(
                Capsule().strokeBorder(
                    Theme.borderStrong, style: StrokeStyle(lineWidth: StatusBadge.edgeWidth, dash: [3, 2]))
            )
            .fixedSize()
    }
}

/// A key cap: the key glyphs in the 11 pt monospaced system face on the raised fill, a control outline with a 2 pt hard shadow under
/// it, and the small radius.
struct Kbd: View {
    let keys: String

    @Environment(\.componentGround) private var ground

    init(_ keys: String) { self.keys = keys }

    var body: some View {
        Text(verbatim: keys)
            .textRole(.monoCaption, lineBox: false)
            .foregroundStyle(Theme.inkBody)
            .padding(.horizontal, Space.s1)
            .frame(minWidth: Metrics.kbdSize, minHeight: Metrics.kbdSize)
            .background {
                let shape = RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                ZStack {
                    shape.fill(Theme.controlEdge).offset(y: Metrics.shadowOffsetSmall / 2)
                    shape.fill(ground == .grouped ? Theme.surfaceMuted : Theme.surfaceRaised)
                    shape.strokeBorder(Theme.controlEdge, lineWidth: StatusBadge.edgeWidth)
                }
            }
            .fixedSize()
            .accessibilityLabel(Text(verbatim: keys))
    }
}
