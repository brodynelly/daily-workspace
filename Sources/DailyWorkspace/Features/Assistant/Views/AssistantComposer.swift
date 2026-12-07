import AppKit
import DailyCore
import SwiftUI

/// The question composer: a multi-line field that grows with the question (up to `maxLines`), then dictation,
/// spoken replies, the selected model and Ask inside it, and one quiet line saying where questions are sent.
/// Disabled while an answer or draft is running. The configurable Ask shortcut sends; Return adds a line.
struct AssistantComposer: View {
    @EnvironmentObject private var assistant: AssistantSession
    @EnvironmentObject private var preferences: Preferences
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var navigation: AppNavigation
    @Binding var text: String

    @FocusState private var focused: Bool
    @StateObject private var voice = AssistantVoiceService()
    @State private var dictationDraft = AssistantVoiceService.Draft()
    @State private var lastSeenTurn: UUID?
    @State private var commandsHovered = false
    var autoFocus = false

    /// The field grows to this many lines, then scrolls.
    static let maxLines = 6
    /// The editor's text inset inside the field (the text view adds its own line padding horizontally).
    private static let editorInset = EdgeInsets(
        top: Space.s3, leading: Space.s2Half, bottom: Space.s1Half, trailing: Space.s2Half)
    /// Where the editor's first glyph sits, for the placeholder and the measuring copy.
    private static let textInset = EdgeInsets(
        top: Space.s3, leading: Space.s2Half + 5, bottom: Space.s1Half, trailing: Space.s2Half + 5)

    var body: some View {
        let submitShortcut = KeyboardShortcutCatalog.binding(for: "assistant.submit", preferences: preferences)
        VStack(alignment: .leading, spacing: Space.s1Half) {
            VStack(alignment: .leading, spacing: 0) {
                editor
                controls(submitShortcut)
            }
            .surface(
                assistant.isStreaming ? Theme.surfaceDisabled : Theme.surfaceRaised,
                edge: focused ? Theme.focusRing : Theme.border,
                radius: Radius.xl,
                lineWidth: focused ? 1.5 : Metrics.borderWidth
            )
            .elevation(.e200)
            if let command = AssistantCommand.parse(text)?.command {
                Text("\(command.usage): \(command.summary)")
                    .textRole(.caption, lineBox: false)
                    .foregroundStyle(Theme.inkMuted)
                    .padding(.horizontal, Space.s1)
                    .accessibilityLabel("Command \(command.title). \(command.summary)")
            }
            voiceStatus
            disclosure(submitShortcut)
        }
        .onAppear { lastSeenTurn = assistant.turns.last?.id }
        .onDisappear { voice.stop() }
        .onChange(of: voice.recognizedText) { _, recognized in
            guard !recognized.isEmpty else { return }
            text = dictationDraft.update(text, with: recognized)
        }
        .onChange(of: assistant.turns.last?.id) { _, id in
            guard let id, id != lastSeenTurn else { return }
            lastSeenTurn = id
            if let answer = assistant.turns.last?.finalAnswer { voice.speakAnswer(answer) }
        }
        .onChange(of: assistant.isEnabled) { _, enabled in
            if !enabled { voice.stop() }
        }
        .onChange(of: assistant.isStreaming) { _, streaming in
            if streaming { voice.stopDictation() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            if voice.isListening { voice.stopDictation() }
        }
    }

    /// The field: an invisible copy of the text sets its height (one line up to `maxLines`), the editor fills it.
    private var editor: some View {
        Text(verbatim: Self.measured(text))
            .font(TextRole.body.font)
            .lineLimit(Self.maxLines)
            .padding(Self.textInset)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .opacity(0)
            .accessibilityHidden(true)
            .overlay(alignment: .topLeading) {
                ZStack(alignment: .topLeading) {
                    TextEditor(text: $text)
                        .font(TextRole.body.font)
                        .foregroundStyle(assistant.isStreaming ? Theme.inkDisabled : Theme.ink)
                        .scrollContentBackground(.hidden)
                        .scrollIndicators(Self.overflows(text) ? .automatic : .never)
                        .focused($focused)
                        .onAppear { if autoFocus { focused = true } }
                        .onChange(of: navigation.assistantComposerFocus) { focused = true }
                        .disabled(assistant.isStreaming)
                        .padding(Self.editorInset)
                        .accessibilityLabel("Question")
                    if text.isEmpty {
                        Text("Ask about a project, what is due, or a note… Type / for commands.")
                            .textRole(.body, lineBox: false)
                            .foregroundStyle(assistant.isStreaming ? Theme.inkDisabled : Theme.inkMuted)
                            .lineLimit(1)
                            .padding(Self.textInset)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
            }
    }

    /// Dictation and spoken replies on the leading side; the selected model and Ask on the trailing side.
    private func controls(_ submitShortcut: ShortcutBinding?) -> some View {
        HStack(spacing: Space.s1) {
            commandsMenu
            let listening = voice.isListening || voice.isRequestingPermission
            Button {
                if listening {
                    voice.stopDictation()
                } else {
                    dictationDraft = AssistantVoiceService.Draft()
                    voice.startDictation()
                }
            } label: {
                Label(listening ? "Stop dictation" : "Dictate question", systemImage: listening ? "mic.fill" : "mic")
                    .labelStyle(.iconOnly)
                    .foregroundStyle(listening ? Theme.info : Theme.inkMuted)
            }
            .buttonStyle(ComposerIconButtonStyle())
            .disabled(assistant.isStreaming || !assistant.isEnabled)
            .help(
                listening
                    ? "Stop dictation and turn off the microphone"
                    : "Dictate a question. Dictation stays on this Mac; review the text, then ask."
            )
            .accessibilityLabel(listening ? "Stop on-device dictation" : "Start on-device dictation")
            Toggle(
                isOn: Binding(
                    get: { voice.speaksReplies },
                    set: { voice.setSpeaksReplies($0) }
                )
            ) {
                Label(
                    "Speak finished replies",
                    systemImage: voice.speaksReplies ? "speaker.wave.2.fill" : "speaker.slash")
            }
            .toggleStyle(SpeakRepliesToggleStyle())
            .disabled(!assistant.isEnabled)
            .help("Speak finished replies aloud with macOS speech")
            Spacer(minLength: Space.s2)
            Text(verbatim: AssistantComposer.modelName(preferences))
                .textRole(.caption, lineBox: false)
                .foregroundStyle(Theme.inkMuted)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(
                    "\(preferences.assistantProvider.title) · \(AssistantComposer.modelName(preferences)). "
                        + "Change it in Settings → AI."
                )
                .accessibilityLabel(
                    Text("Model: \(preferences.assistantProvider.title) \(AssistantComposer.modelName(preferences))"))
            Button(action: send) {
                Image(systemName: "arrow.up")
                    .iconRole(.control)
                    .fontWeight(.semibold)
            }
            .buttonStyle(ComposerSendButtonStyle())
            .keyboardShortcut(submitShortcut?.menuShortcut)
            .disabled(!canSend)
            .help(submitShortcut.map { "Ask (\(KeyboardShortcutCatalog.label(for: $0)))" } ?? "Ask")
            .accessibilityLabel("Ask")
        }
        .padding(.horizontal, Space.s2Half)
        .padding(.bottom, Space.s2)
    }

    @ViewBuilder private var voiceStatus: some View {
        if voice.isListening {
            Text("Listening on this Mac. Click the microphone again to stop.")
                .textRole(.caption, lineBox: false)
                .foregroundStyle(Theme.inkBody)
                .accessibilityAddTraits(.updatesFrequently)
        } else if voice.isRequestingPermission {
            Text("Waiting for microphone and Speech Recognition permission…")
                .textRole(.caption, lineBox: false)
                .foregroundStyle(Theme.inkBody)
        }
        if let error = voice.error {
            Text(error)
                .textRole(.caption, lineBox: false)
                .foregroundStyle(Theme.inkMuted)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel(error)
        }
    }

    /// Where questions go, in one quiet line (the whole sentence on hover), and the Ask shortcut.
    private func disclosure(_ submitShortcut: ShortcutBinding?) -> some View {
        let engine = preferences.assistantRuntime.engine
        let full = Self.disclosure(for: preferences.assistantProvider, engine: engine)
        return HStack(alignment: .firstTextBaseline, spacing: Space.s3) {
            ViewThatFits(in: .horizontal) {
                Text(full).fixedSize()
                Text(Self.shortDisclosure(for: preferences.assistantProvider, engine: engine))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .help(full + " " + Self.readOnlyNote)
            .accessibilityLabel(full)
            Spacer(minLength: 0)
            if let submitShortcut {
                Text("\(KeyboardShortcutCatalog.label(for: submitShortcut)) to ask")
                    .fixedSize()
                    .accessibilityHidden(true)
            }
        }
        .textRole(.caption, lineBox: false)
        .foregroundStyle(Theme.inkMuted)
        .padding(.horizontal, Space.s1)
    }

    /// The vault commands (`/today`, `/capture` …): picking one starts the question with it.
    private var commandsMenu: some View {
        Menu {
            ForEach(AssistantCommand.all) { command in
                Button {
                    text = command.argument == nil ? "/\(command.name)" : "/\(command.name) "
                    focused = true
                } label: {
                    Label("\(command.usage) · \(command.title)", systemImage: command.symbol)
                }
            }
        } label: {
            Label("Commands", systemImage: "slash.circle")
                .labelStyle(.iconOnly)
                .foregroundStyle(commandsHovered ? Theme.ink : Theme.inkMuted)
                .frame(width: Metrics.controlMd, height: Metrics.controlMd)
                .background(Circle().fill(commandsHovered && !assistant.isStreaming ? Theme.softFill : .clear))
                .contentShape(Circle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .onHover { commandsHovered = $0 }
        .disabled(assistant.isStreaming)
        .help("Vault commands")
        .accessibilityLabel("Vault commands")
    }

    private var canSend: Bool {
        !assistant.isStreaming && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func send() {
        guard canSend else { return }
        assistant.send(text, pageFocus: AssistantPageFocus.current(section: navigation.section, model: model))
        // The draft is kept when the question was not sent (no key, or the Assistant is off).
        if assistant.isStreaming { text = "" }
    }

}

extension AssistantComposer {
    // MARK: Text

    /// The full disclosure: what is sent, and to whom. The Luuna engine sends through Luuna's agent host.
    static func disclosure(for provider: AssistantProvider, engine: AssistantEngine = .local) -> String {
        "Questions and the sources read to answer them are sent to "
            + (engine == .luuna ? "Luuna's agent host, then to " : "")
            + (provider == .openRouter ? "OpenRouter and its selected model provider." : "Anthropic.")
    }

    /// What the Assistant's lookups can do, after the disclosure on hover.
    static let readOnlyNote =
        "Vault changes follow Settings → AI → Agent; anything not auto-applied waits for your review."

    /// The disclosure when the full sentence does not fit on one line.
    static func shortDisclosure(for provider: AssistantProvider, engine: AssistantEngine = .local) -> String {
        let via = engine == .luuna ? " through Luuna" : ""
        return provider == .openRouter ? "Sent to OpenRouter\(via) and its model provider" : "Sent to Anthropic\(via)"
    }

    /// The model questions go to: the one chosen in Settings, or the provider's default.
    static func modelName(_ preferences: Preferences) -> String {
        let chosen = preferences.selectedAssistantModel.trimmingCharacters(in: .whitespacesAndNewlines)
        if !chosen.isEmpty { return chosen }
        return preferences.assistantProvider == .anthropic
            ? AssistantSession.defaultModel : WorkspaceSettings.defaultOpenRouterModel
    }

    /// The text the field measures: a space for an empty field, and a trailing space after a final line break
    /// so the new empty line counts.
    static func measured(_ text: String) -> String {
        if text.isEmpty { return " " }
        return text.hasSuffix("\n") ? text + " " : text
    }

    /// Whether the question is probably longer than the field shows (so its scroller is offered).
    static func overflows(_ text: String) -> Bool {
        text.filter(\.isNewline).count >= maxLines || text.count > maxLines * 60
    }
}

/// Spoken replies as a quiet icon toggle: the speaker when on, the struck-out speaker when off, with its state
/// for VoiceOver.
private struct SpeakRepliesToggleStyle: ToggleStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            configuration.label
                .labelStyle(.iconOnly)
                .foregroundStyle(configuration.isOn ? Theme.ink : (hovered ? Theme.ink : Theme.inkMuted))
                .frame(width: Metrics.controlMd, height: Metrics.controlMd)
                .background(Circle().fill(hovered && isEnabled ? Theme.softFill : .clear))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .animation(Motion.stateChange(reduceMotion: reduceMotion), value: hovered)
        .accessibilityValue(Text(configuration.isOn ? "On" : "Off"))
    }
}

/// Circular ghost icon button for composer controls (dictation, commands).
private struct ComposerIconButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed && isEnabled
        configuration.label
            .frame(width: Metrics.controlMd, height: Metrics.controlMd)
            .background(
                Circle().fill(
                    !isEnabled ? .clear : (pressed ? Theme.softFillHover : (hovered ? Theme.softFill : .clear)))
            )
            .contentShape(Circle())
            .onHover { hovered = $0 }
            .animation(Motion.stateChange(reduceMotion: reduceMotion), value: hovered)
    }
}

/// High-contrast circular ChatGPT-style send button (`Theme.highlight` / `Theme.inkOnHighlight`).
private struct ComposerSendButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed && isEnabled
        let fill: Color =
            if !isEnabled {
                Theme.surfaceDisabled
            } else if pressed {
                Theme.highlightActive
            } else if hovered {
                Theme.highlightHover
            } else {
                Theme.highlight
            }
        configuration.label
            .foregroundStyle(isEnabled ? Theme.inkOnHighlight : Theme.inkDisabled)
            .frame(width: Metrics.controlMd, height: Metrics.controlMd)
            .background(Circle().fill(fill))
            .contentShape(Circle())
            .scaleEffect(pressed && !reduceMotion ? 0.96 : 1)
            .onHover { hovered = $0 }
            .animation(Motion.stateChange(reduceMotion: reduceMotion), value: pressed)
            .animation(Motion.stateChange(reduceMotion: reduceMotion), value: hovered)
    }
}
