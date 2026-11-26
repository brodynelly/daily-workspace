import SwiftUI

/// A toned box (Mantine Alert) for outages, open questions and a source's activity: the tone's soft ground
/// with its shape mark at the lead and body ink. Untoned, it is a muted note on the muted surface.
struct Callout<Content: View>: View {
    var tone: Tone?
    @ViewBuilder var content: Content

    init(tone: Tone? = nil, @ViewBuilder content: () -> Content) {
        self.tone = tone
        self.content = content()
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.s4) {
            if let tone {
                ToneMark(tone: tone).alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
            }
            VStack(alignment: .leading, spacing: Space.s2) { content }
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .textRole(.bodySmall, lineBox: false)
        .foregroundStyle(tone == nil ? Theme.inkMuted : Theme.inkBody)
        .padding(Space.s4)
        .background(
            RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                .fill(tone?.background ?? Theme.surfaceMuted)
        )
        .accessibilityElement(children: .combine)
    }
}

extension Callout where Content == Text {
    init(_ text: String, tone: Tone? = nil) {
        self.init(tone: tone) { Text(text) }
    }
}

/// A recorded reason in the tone of the state it explains: a 3 pt tone rule, the tone's mark, and the
/// reason in the tone's colour. With `next`, the next allowed step follows flush under it.
struct ReasonNote: View {
    let reason: String
    let tone: Tone
    var next: String?

    init(_ reason: String, tone: Tone, next: String? = nil) {
        self.reason = reason
        self.tone = tone
        self.next = next
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s1) {
            HStack(alignment: .firstTextBaseline, spacing: Space.s1Half) {
                ToneMark(tone: tone).alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
                Text(reason).fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(tone.foreground)
            .ruled(tone.markColor)
            if let next { NextStepNote(next) }
        }
        .textRole(.bodySmall, lineBox: false)
    }
}

/// The next allowed step, on its own line, ruled in the accent: the accent means Brody acts.
struct NextStepNote: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .textRole(.bodySmall, lineBox: false)
            .foregroundStyle(Theme.inkBody)
            .fixedSize(horizontal: false, vertical: true)
            .ruled(Theme.accent)
            .accessibilityLabel(Text("Next step: \(text)"))
    }
}

extension View {
    /// A 3 pt leading rule with the content inset 8 pt from it.
    fileprivate func ruled(_ color: Color) -> some View {
        padding(.leading, Space.s2)
            .overlay(alignment: .leading) {
                Rectangle().fill(color).frame(width: Metrics.ruleWidth).accessibilityHidden(true)
            }
    }
}

/// The one empty, permission and error state: compact, top-aligned where the content would be, never a box
/// floating mid-page. An icon, a title that says what is missing or what happened as a plain fact, one sentence
/// (the reason, then what fixes it), and at most one action, only where a control that fixes it exists.
///
/// - `tone` adds the state's mark beside the title, for a permission or a failure (colour is never the only
///   signal). Leave it nil for a plain empty list.
/// - Put it where the list or content would start (first in the page or panel), not in a centring frame.
/// - The action is usually one `Button` in `.primary` (the view's one accent) or `.secondary`.
struct EmptyState<Action: View>: View {
    let title: String
    var description: String?
    var systemImage: String?
    var tone: Tone?
    @ViewBuilder var action: Action

    init(
        _ title: String, description: String? = nil, systemImage: String? = nil, tone: Tone? = nil,
        @ViewBuilder action: () -> Action
    ) {
        self.title = title
        self.description = description
        self.systemImage = systemImage
        self.tone = tone
        self.action = action()
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.s3) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: iconSize, weight: .regular))
                    .foregroundStyle(.secondary)
                    .frame(width: iconWidth)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: Space.s1) {
                HStack(alignment: .firstTextBaseline, spacing: Space.s1Half) {
                    if let tone { ToneMark(tone: tone) }
                    Text(title)
                        .textRole(.bodyStrong, lineBox: false)
                        .foregroundStyle(Theme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let description {
                    Text(description)
                        .textRole(.bodySmall, lineBox: false)
                        .foregroundStyle(Theme.inkMuted)
                        .frame(maxWidth: Metrics.emptyDescriptionMax, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                action
                    .controlSize(.regular)
                    .padding(.top, Space.s1Half)
            }
        }
        .padding(.vertical, Space.s2)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .contain)
    }

    private var iconSize: CGFloat { 17 }
    private var iconWidth: CGFloat { 22 }
}

extension EmptyState where Action == EmptyView {
    init(_ title: String, description: String? = nil, systemImage: String? = nil, tone: Tone? = nil) {
        self.init(title, description: description, systemImage: systemImage, tone: tone) { EmptyView() }
    }
}
