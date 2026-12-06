import SwiftUI

/// The conversation, oldest first, then the live turn. While the reader is at the bottom, new content keeps it
/// there; scrolling up releases it, and returning to the bottom follows again. Instant under Reduce Motion.
///
/// On the Assistant screen the turns sit in a centred reading column (`Metrics.readingWidth`) while the scroll
/// view spans the whole width; `compact` (the AI inspector) uses the width it is given.
struct AssistantTranscript: View {
    @EnvironmentObject private var assistant: AssistantSession
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// A turn the conversation details asked to show.
    @Binding var reveal: UUID?
    var compact = false

    @State private var following = true

    private static let bottomID = "assistant-transcript-bottom"

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: compact ? Space.s5 : Space.s6) {
                    if assistant.turns.isEmpty, !assistant.isStreaming {
                        if compact {
                            EmptyState(
                                "No questions yet",
                                description:
                                    "Ask about a project, what is due, or a note. Each answer lists what it read.",
                                systemImage: "text.bubble")
                        } else {
                            VStack(spacing: Space.s2) {
                                Text("Ask about your day")
                                    .textRole(.pageTitle)
                                    .foregroundStyle(Theme.ink)
                                    .accessibilityAddTraits(.isHeader)
                                Text("Search notes, projects, open loops and your calendar with cited sources.")
                                    .textRole(.bodySmall, lineBox: false)
                                    .foregroundStyle(Theme.inkMuted)
                                    .multilineTextAlignment(.center)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.top, Space.s12)
                        }
                        AssistantSuggestions(compact: compact)
                    }
                    ForEach(assistant.turns) { turn in
                        AssistantTurnView(turn: turn, compact: compact).id(turn.id)
                    }
                    if assistant.isStreaming { AssistantLiveTurn(compact: compact) }
                    Color.clear
                        .frame(height: 1)
                        .id(Self.bottomID)
                        .onAppear { following = true }
                        .onDisappear { following = false }
                }
                .frame(maxWidth: compact ? .infinity : Metrics.readingWidth, alignment: .leading)
                .padding(.horizontal, compact ? 0 : Metrics.pagePadding.leading)
                .padding(.top, compact ? Space.s3 : Metrics.pagePadding.top)
                .padding(.bottom, Space.s4)
                .frame(maxWidth: .infinity)
            }
            // Coming back to the screen shows the latest exchange.
            .onAppear { proxy.scrollTo(Self.bottomID, anchor: .bottom) }
            .onChange(of: assistant.pendingQuestion) { _, question in
                // A new question always shows its live answer.
                if question != nil { follow(proxy, force: true) }
            }
            .onChange(of: assistant.liveText) { follow(proxy) }
            .onChange(of: assistant.liveToolCalls) { follow(proxy) }
            .onChange(of: assistant.turns.count) { follow(proxy) }
            .onChange(of: reveal) { _, id in
                guard let id else { return }
                withAnimation(Motion.stateChange(reduceMotion: reduceMotion)) { proxy.scrollTo(id, anchor: .top) }
                reveal = nil
            }
            .overlay(alignment: .bottom) {
                if !following, assistant.isStreaming {
                    Button("Latest", systemImage: "arrow.down") { follow(proxy, force: true) }
                        .buttonStyle(.secondary)
                        .controlSize(.small)
                        .padding(Space.s3)
                        .help("Follow the answer as it arrives")
                }
            }
        }
    }

    private func follow(_ proxy: ScrollViewProxy, force: Bool = false) {
        guard following || force else { return }
        following = true
        if reduceMotion {
            proxy.scrollTo(Self.bottomID, anchor: .bottom)
        } else {
            withAnimation(Motion.easeOut(0.16)) { proxy.scrollTo(Self.bottomID, anchor: .bottom) }
        }
    }
}

/// One finished exchange: the question on the trailing side, then the answer as full-width prose.
struct AssistantTurnView: View {
    let turn: AssistantTurn
    var compact = false

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s3) {
            AssistantQuestion(text: turn.question, askedAt: turn.askedAt, compact: compact)
            AssistantAnswer(turn: turn)
        }
    }
}

/// The question as asked, on the trailing side with its time below.
struct AssistantQuestion: View {
    let text: String
    var askedAt: Date?
    var compact = false

    var body: some View {
        HStack(spacing: 0) {
            Spacer(minLength: compact ? Space.s8 : Space.s12 * 2)
            VStack(alignment: .trailing, spacing: Space.s1) {
                Text(verbatim: text)
                    .textRole(.body, lineBox: false)
                    .foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .padding(.horizontal, Space.s4)
                    .padding(.vertical, Space.s2Half)
                    .surface(Theme.surfaceMuted, radius: Radius.card)
                if let askedAt {
                    Text(askedAt, format: .dateTime.hour().minute())
                        .textRole(.caption, lineBox: false)
                        .foregroundStyle(Theme.inkMuted)
                        .monospacedDigit()
                        .padding(.trailing, Space.s1)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("You asked: \(text)"))
    }
}

/// A finished answer as prose: a mark for an uncited status claim and the model that served it when it was a
/// fallback, the Markdown text, the sources as chips (a note opens in Notes), then the lookups behind it, with
/// a quiet More menu when the answer read a note it could become a draft of.
struct AssistantAnswer: View {
    let turn: AssistantTurn

    var body: some View {
        let unverified = AnswerClaims.isUnverified(answer: turn.answer, citations: turn.citations)
        let chips = AnswerSources.chips(answer: turn.answer, citations: turn.citations)
        VStack(alignment: .leading, spacing: Space.s3) {
            if unverified || turn.fallbackModel != nil {
                HStack(spacing: Space.s2) {
                    if unverified {
                        StatusBadge("unverified", tone: .neutral)
                            .help("This answer mentions a status, but no lookup returned a record ID to back it.")
                            .accessibilityLabel("Unverified: no lookup returned a record ID for this status")
                    }
                    if let fallback = turn.fallbackModel {
                        Tag("Answered by \(fallback)")
                            .help("A server-side fallback answered instead of the model chosen in Settings.")
                    }
                }
            }
            MarkdownText(turn.answer)
            if !chips.isEmpty { AnswerSourceChips(chips: chips) }
            if !turn.toolCalls.isEmpty {
                ToolCallsDisclosure(calls: turn.toolCalls) {
                    if let draft = AssistantNoteDraft.from(turn) { AnswerMoreMenu(draft: draft) }
                }
            }
            if !turn.usage.isEmpty {
                Text(turn.usageLine)
                    .textRole(.caption, lineBox: false)
                    .foregroundStyle(Theme.inkMuted)
                    .help("Tokens this answer used across all its lookup rounds. Cached input costs much less.")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
    }
}

extension AssistantNoteDraft {
    /// The note draft an answer can become: its final text and the Markdown notes it read, listed as sources.
    /// Nil when the answer read no note; then it offers no draft.
    static func from(_ turn: AssistantTurn) -> AssistantNoteDraft? {
        let paths = turn.citations.compactMap { citation in
            citation.kind == .path && citation.value.lowercased().hasSuffix(".md") ? citation.value : nil
        }
        guard !paths.isEmpty else { return nil }
        let text = turn.finalAnswer + "\n\nSources:\n" + paths.map { "- \($0)" }.joined(separator: "\n")
        return AssistantNoteDraft(text: text, paths: paths)
    }
}

/// An answer's quiet More menu. "Draft a note from this answer…" opens Notes to review the cited text and choose
/// a Markdown path; nothing is saved until the person confirms there (`AppNavigation.reviewedAssistantNote`).
struct AnswerMoreMenu: View {
    @EnvironmentObject private var navigation: AppNavigation
    let draft: AssistantNoteDraft

    var body: some View {
        Menu {
            Button("Draft a note from this answer…") {
                navigation.reviewedAssistantNote = draft
                navigation.notesMode = .editor
                navigation.section = .notes
            }
        } label: {
            Image(systemName: "ellipsis.circle")
                .accessibilityLabel("More actions for this answer")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        // Quiet, not the accent: opening a menu is not yet the action.
        .tint(Theme.inkMuted)
        .help("More actions for this answer")
    }
}

/// The answer being written: the question, what it is doing, the lookups so far, and the text so far with a
/// steady caret. A restart draft in progress shows only what it is doing.
struct AssistantLiveTurn: View {
    @EnvironmentObject private var assistant: AssistantSession
    var compact = false

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s3) {
            if let question = assistant.pendingQuestion { AssistantQuestion(text: question, compact: compact) }
            VStack(alignment: .leading, spacing: Space.s3) {
                HStack(spacing: Space.s2) {
                    StreamingDots()
                    Text(status).textRole(.caption, lineBox: false).foregroundStyle(Theme.inkMuted)
                }
                if !assistant.liveToolCalls.isEmpty {
                    ToolCallList(calls: assistant.liveToolCalls, live: true)
                }
                if !assistant.liveText.isEmpty {
                    liveAnswer(LiveAnswerText.split(assistant.liveText))
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(Text(verbatim: assistant.liveText))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// The text so far: the finished lines as blocks, then the line still being written, inline, with the caret.
    private func liveAnswer(_ live: LiveAnswerText) -> some View {
        VStack(alignment: .leading, spacing: Space.s2) {
            if !live.completed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                MarkdownText(live.completed)
            }
            Text("\(Text(MarkdownBlock.inline(live.partial)))\(Self.caret)")
                .font(TextRole.body.font)
                .lineSpacing(MarkdownText.extraLeading)
                .foregroundStyle(Theme.inkBody)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// The tail caret: steady (evidence never pulses), in the active tone, and not part of the text.
    private static var caret: Text { Text(verbatim: " ▍").foregroundStyle(Theme.info) }

    private var status: String {
        if assistant.pendingQuestion == nil { return "Drafting where you left off" }
        if assistant.liveToolCalls.contains(where: { $0.citations.isEmpty && !$0.isError }),
            assistant.liveText.isEmpty
        {
            return "Looking things up"
        }
        return assistant.liveText.isEmpty ? "Thinking" : "Answering"
    }
}

/// An answer's Markdown as blocks (headings, lists, quotes, fenced code, rules) with inline Markdown inside them,
/// at the body size and selectable (`MarkdownBlocksView`). Presentation only: the text sent, kept and copied is the
/// answer as written.
struct MarkdownText: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        MarkdownBlocksView(text, baseSize: Self.baseSize, headings: .compact, lineSpacing: Self.extraLeading)
    }

    static let baseSize = TextRole.body.size
    /// A little more room between prose lines than the 13/16 body box, for answers several lines long.
    static let extraLeading: CGFloat = 2
}

/// A streaming answer split at its last line break: the finished lines (drawn as blocks) and the line still being
/// written (drawn inline, so a half-typed list mark or fence never reflows the lines above it).
struct LiveAnswerText: Equatable {
    let completed: String
    let partial: String

    static func split(_ text: String) -> LiveAnswerText {
        guard let lastBreak = text.lastIndex(of: "\n") else { return LiveAnswerText(completed: "", partial: text) }
        return LiveAnswerText(
            completed: String(text[..<lastBreak]), partial: String(text[text.index(after: lastBreak)...]))
    }
}

/// The deliberately simple check behind the "unverified" mark: an answer that mentions a status
/// while no lookup returned a record ID.
enum AnswerClaims {
    static let statusWords: Set<String> = [
        "status", "done", "completed", "closed", "overdue", "blocked", "incomplete", "archived", "in_progress",
    ]

    static func isUnverified(answer: String, citations: [ToolCitation]) -> Bool {
        !citations.contains { $0.kind == .record } && mentionsStatus(answer)
    }

    static func mentionsStatus(_ text: String) -> Bool {
        let words = text.split { !($0.isLetter || $0 == "_") }.map(String.init)
        return words.contains { statusWords.contains($0.lowercased()) }
    }
}
