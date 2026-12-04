import SwiftUI

/// The one status chip: the source's own status text, verbatim, in a compact capsule on the tone's soft ground
/// with its shape mark (colour, mark and words, so colour is never the only signal). Never transforms case and
/// never adds words. Untoned, it is a plain chip on the strong fill. It never animates.
struct StatusBadge: View {
    let text: String
    var tone: Tone?

    init(_ text: String, tone: Tone?) {
        self.text = text
        self.tone = tone
    }

    /// The mark inside a badge, a step smaller than a free-standing mark so it sits on the 11 pt text.
    static let markSize: CGFloat = 7
    /// A badge's (and a tag's) height: compact, like the capsules macOS draws beside list rows.
    static let height: CGFloat = 16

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
        .padding(.horizontal, Space.s1Half)
        .frame(minHeight: Self.height)
        .background(Capsule().fill(tone?.background ?? Theme.fillStrong))
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: text))
    }
}

/// A static descriptor chip ("project:alpha", "Local", "read-only"): outlined and untoned, quieter than a status.
struct Tag: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(verbatim: text)
            .font(.system(size: TextRole.caption.size, weight: .medium))
            .textCase(nil)
            .lineLimit(1)
            .fixedSize()
            .foregroundStyle(Theme.inkBody)
            .padding(.horizontal, Space.s1Half)
            .frame(minHeight: StatusBadge.height)
            .overlay(Capsule().strokeBorder(Theme.border, lineWidth: Metrics.borderWidth))
            .fixedSize()
    }
}

/// A key cap: the key glyphs in 11 pt medium on the quiet fill of its ground, a hairline edge and the small
/// radius, like the shortcuts macOS shows in menus.
struct Kbd: View {
    let keys: String

    @Environment(\.componentGround) private var ground

    init(_ keys: String) { self.keys = keys }

    var body: some View {
        Text(verbatim: keys)
            .font(.system(size: TextRole.caption.size, weight: .medium))
            .foregroundStyle(Theme.inkMuted)
            .padding(.horizontal, Space.s1)
            .frame(minWidth: Metrics.kbdSize, minHeight: Metrics.kbdSize)
            .background {
                RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                    .fill(ground.quietFill)
                    .overlay {
                        RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                            .strokeBorder(Theme.separator, lineWidth: Metrics.borderWidth)
                    }
            }
            .fixedSize()
            .accessibilityLabel(Text(verbatim: keys))
    }
}
