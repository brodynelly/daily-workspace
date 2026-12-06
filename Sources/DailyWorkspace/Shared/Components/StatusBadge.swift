import SwiftUI

/// The one status chip: the source's own status text, verbatim, in a borderless soft tinted capsule with its
/// shape mark (colour, mark and words, so colour is never the only signal). Never transforms case and never adds
/// words. Untoned, it is a quiet pill on the strong fill. It never animates.
struct StatusBadge: View {
    let text: String
    var tone: Tone?
    var pill = true

    init(_ text: String, tone: Tone?, pill: Bool = true) {
        self.text = text
        self.tone = tone
        self.pill = pill
    }

    /// The mark inside a badge, a step smaller than a free-standing mark so it sits on the 11 pt text.
    static let markSize: CGFloat = 7
    /// A badge's (and a tag's) height.
    static let height: CGFloat = Metrics.badgeHeight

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
        .background {
            if pill {
                Capsule(style: .continuous).fill(tone?.background ?? Theme.fillStrong)
            } else {
                RoundedRectangle(cornerRadius: Radius.xs, style: .continuous).fill(
                    tone?.background ?? Theme.fillStrong)
            }
        }
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: text))
    }
}

/// A static descriptor chip ("project:alpha", "Local", "read-only"): a borderless clean neutral capsule,
/// quieter than a status.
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
            .background(Capsule(style: .continuous).fill(Theme.fill))
            .fixedSize()
    }
}

/// A key cap: the key glyphs in the 11 pt monospaced system face on a subtle neutral fill with a quiet hairline
/// border and the small radius.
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
                shape
                    .fill(ground == .grouped ? Theme.surfaceMuted : Theme.fill)
                    .overlay(shape.strokeBorder(Theme.border, lineWidth: Metrics.borderWidth))
            }
            .fixedSize()
            .accessibilityLabel(Text(verbatim: keys))
    }
}
