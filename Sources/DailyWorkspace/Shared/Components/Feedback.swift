import SwiftUI

/// A toned box for a page-level outage: the tone's soft ground with its shape mark at the lead and body ink.
/// Untoned, it is a muted note on the muted surface. For a reason inside a section or beside a control, use the
/// lighter `ReasonNote` (mark and words, no box) or `EmptyState`.
struct Callout<Content: View>: View {
    var tone: Tone?
    @ViewBuilder var content: Content

    init(tone: Tone? = nil, @ViewBuilder content: () -> Content) {
        self.tone = tone
        self.content = content()
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.s3) {
            if let tone {
                ToneMark(tone: tone).alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
            }
            VStack(alignment: .leading, spacing: Space.s2) { content }
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .textRole(.body, lineBox: false)
        .foregroundStyle(tone == nil ? Theme.inkMuted : Theme.inkBody)
        .padding(Space.s4)
        .surface(
            tone?.background ?? Theme.surfaceMuted,
            edge: tone.map { $0.markColor.opacity(0.25) } ?? Theme.separator,
            radius: Radius.lg,
            lineWidth: Metrics.borderWidth
        )
        .accessibilityElement(children: .combine)
    }
}

extension Callout where Content == Text {
    init(_ text: String, tone: Tone? = nil) {
        self.init(tone: tone) { Text(text) }
    }
}

/// A recorded reason in the tone of the state it explains, inline where it applies: the tone's mark, then the
/// reason in the tone's colour (mark, colour and words, no box). With `next`, the next allowed step follows under
/// the reason's text.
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
            HStack(alignment: .firstTextBaseline, spacing: Self.markGap) {
                ToneMark(tone: tone).alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
                Text(reason).fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(tone.foreground)
            if let next {
                NextStepNote(next).padding(.leading, Metrics.markSize + Self.markGap)
            }
        }
        .textRole(.bodySmall, lineBox: false)
    }

    private static let markGap = Space.s1Half
}

/// The next allowed step, on its own line in the body ink. Where buttons already offer the step, say it in the
/// surrounding text instead.
struct NextStepNote: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .textRole(.bodySmall, lineBox: false)
            .foregroundStyle(Theme.inkBody)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityLabel(Text("Next step: \(text)"))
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
        HStack(alignment: .top, spacing: Space.s3) {
            if let systemImage {
                Image(systemName: systemImage)
                    .iconRole(.leading)
                    .foregroundStyle(tone?.foreground ?? Theme.inkMuted)
                    .frame(width: Metrics.controlLg, height: Metrics.controlLg)
                    .background(
                        RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                            .fill(tone?.background ?? Theme.fill)
                    )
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
                    .padding(.top, Space.s2)
            }
        }
        .padding(.vertical, Space.s2)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .contain)
    }
}

extension EmptyState where Action == EmptyView {
    init(_ title: String, description: String? = nil, systemImage: String? = nil, tone: Tone? = nil) {
        self.init(title, description: description, systemImage: systemImage, tone: tone) { EmptyView() }
    }
}
