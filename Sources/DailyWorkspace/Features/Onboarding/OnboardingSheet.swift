import SwiftUI

extension View {
    /// First-launch setup as a sheet over the main window (`OnboardingGate`). Decided once, when the window
    /// appears, so choosing a vault during setup does not close it.
    func firstLaunchOnboarding() -> some View { modifier(FirstLaunchOnboarding()) }
}

private struct FirstLaunchOnboarding: ViewModifier {
    @EnvironmentObject private var model: AppModel
    @State private var flow: OnboardingFlow?

    func body(content: Content) -> some View {
        content
            .onAppear {
                guard flow == nil, model.preferences.needsOnboarding else { return }
                flow = OnboardingFlow(actions: .workspace(model))
            }
            .sheet(item: $flow) { OnboardingSheet(flow: $0) }
    }
}

/// The setup sheet: one page at a time on the overlay surface, then the page indicator with Skip, Back and
/// Continue (Finish on the last page). Continue is the sheet's one accent action and its default (Return); Skip
/// is its cancel action (Esc). Only these buttons close it.
struct OnboardingSheet: View {
    @ObservedObject var flow: OnboardingFlow
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let width: CGFloat = 560
    /// Every page fits this height, so the sheet keeps its size from page to page; longer text grows it.
    static let minHeight: CGFloat = 440

    var body: some View {
        VStack(spacing: 0) {
            page
                .id(flow.step)
                .transition(.opacity)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .padding(.horizontal, Space.s8 + Space.s2)
                .padding(.top, Space.s8)
                .padding(.bottom, Space.s4)
            OnboardingControls(flow: flow)
                .padding(.horizontal, Space.s5)
                .padding(.bottom, Space.s5)
        }
        .frame(width: Self.width)
        .frame(minHeight: Self.minHeight)
        .background(Theme.surfaceOverlay)
        .animation(Motion.stateChange(reduceMotion: reduceMotion), value: flow.step)
        .interactiveDismissDisabled()
        .onChange(of: flow.exit) { _, exit in
            if exit != nil { dismiss() }
        }
    }

    @ViewBuilder private var page: some View {
        switch flow.step {
        case .welcome: OnboardingWelcomeStep()
        case .vault: OnboardingVaultStep(flow: flow)
        case .calendar: OnboardingCalendarStep(flow: flow)
        case .assistant: OnboardingAssistantStep(flow: flow)
        }
    }
}

/// Skip on the leading edge, the page indicator centred, Back and Continue (or Finish) on the trailing edge.
private struct OnboardingControls: View {
    @ObservedObject var flow: OnboardingFlow

    var body: some View {
        HStack(spacing: Space.s2) {
            if !flow.isLastStep {
                Button("Skip") { flow.skip() }
                    .buttonStyle(.secondary)
                    .keyboardShortcut(.cancelAction)
                    .help("Skip setup and go to Today. You can choose a vault and allow access in Settings (Esc)")
            }
            Spacer(minLength: Space.s4)
            if !flow.isFirstStep {
                Button("Back") { flow.back() }
                    .buttonStyle(.secondary)
            }
            Button(flow.isLastStep ? "Finish" : "Continue") { flow.advance() }
                .buttonStyle(.primary)
                .keyboardShortcut(.defaultAction)
                .help(flow.isLastStep ? "Finish setup and go to Today (Return)" : "Continue (Return)")
        }
        .controlSize(.regular)
        .overlay { OnboardingPageIndicator(flow: flow) }
    }
}

/// One dot per page, the current one in ink. Decorative beside VoiceOver's "Step 2 of 4".
private struct OnboardingPageIndicator: View {
    @ObservedObject var flow: OnboardingFlow

    static let dotSize: CGFloat = 7

    var body: some View {
        HStack(spacing: Space.s2) {
            ForEach(OnboardingFlow.Step.allCases, id: \.self) { step in
                Circle()
                    .fill(step == flow.step ? Theme.ink : Theme.borderStrong)
                    .frame(width: Self.dotSize, height: Self.dotSize)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(flow.position))
        .accessibilityValue(Text(flow.step.title))
    }
}

/// A page's frame: its symbol, title and one lead sentence centred at the top, then the page's own content in a
/// leading-aligned column.
struct OnboardingPage<Content: View>: View {
    let systemImage: String
    let title: String
    let lead: String
    @ViewBuilder var content: Content

    init(systemImage: String, title: String, lead: String, @ViewBuilder content: () -> Content) {
        self.systemImage = systemImage
        self.title = title
        self.lead = lead
        self.content = content()
    }

    static var symbolSize: CGFloat { 30 }

    var body: some View {
        VStack(spacing: Space.s5) {
            VStack(spacing: Space.s2) {
                Image(systemName: systemImage)
                    .font(.system(size: Self.symbolSize, weight: .regular))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(Theme.inkMuted)
                    .frame(height: Self.symbolSize + Space.s2)
                    .accessibilityHidden(true)
                Text(title)
                    .textRole(.pageTitle, lineBox: false)
                    .foregroundStyle(Theme.ink)
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)
                Text(lead)
                    .textRole(.body, lineBox: false)
                    .foregroundStyle(Theme.inkBody)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: Space.s3) { content }
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// A grouped box for one source's state: what it is and its status, why, and the control that changes it.
struct OnboardingStatusBox<Content: View>: View {
    @ViewBuilder var content: Content

    init(@ViewBuilder content: () -> Content) { self.content = content() }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s2) { content }
            .groupedSurface()
            .accessibilityElement(children: .contain)
    }
}

/// A quiet line under a page's content: where the choice lives later.
struct OnboardingFootnote: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .textRole(.caption, lineBox: false)
            .foregroundStyle(Theme.inkMuted)
            .fixedSize(horizontal: false, vertical: true)
    }
}
