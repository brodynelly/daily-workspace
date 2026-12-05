import SwiftUI

extension AppModel.CaptureDestination {
    /// Explain the selected owner before saving; the save is still performed by AppModel.
    var hint: String {
        switch self {
        case .task: return "Due today · saved in your local tasks"
        case .note: return "Appended as a list item to today's note in the vault"
        case .quickNotes: return "Review an entry in 02-areas/personal-development/quick-notes.md"
        case .inbox: return "Name and review a new Markdown note directly in 00-inbox/"
        }
    }

    var captureSymbol: String {
        switch self {
        case .task: return "checklist"
        case .note: return "note.text"
        case .quickNotes: return "text.badge.plus"
        case .inbox: return "tray.full"
        }
    }

    var captureSummary: String {
        switch self {
        case .task: return "An action for today"
        case .note: return "A thought to keep"
        case .quickNotes: return "A small idea for later review"
        case .inbox: return "A substantial idea with its own note"
        }
    }

    /// A vault note destination opens the exact-path review before anything is written.
    var needsReview: Bool { self == .quickNotes || self == .inbox }

    /// The sheet's default button: Capture saves at once; a vault note destination opens its review first.
    var commitTitle: String { needsReview ? "Review…" : "Capture" }

    /// What the text field asks for.
    var fieldLabel: String { self == .task ? "Task" : "Note" }
    var fieldPrompt: String { self == .task ? "What needs doing?" : "What would you like to remember?" }

    /// The destination as the "Save to" menu lists it, in sentence case (Quick Notes is the note's name).
    var menuTitle: String {
        switch self {
        case .task: return "Task for today"
        case .note: return "Today's note"
        case .quickNotes: return "Quick Notes"
        case .inbox: return "Inbox note"
        }
    }

    /// The one label of the destination picker, in the Capture sheet and on Today.
    static let pickerLabel = "Save to"
}

/// The destination picker the Capture sheet and Today's inline capture share: the same label, items and icons.
struct CaptureDestinationPicker: View {
    @Binding var destination: AppModel.CaptureDestination

    var body: some View {
        Picker(AppModel.CaptureDestination.pickerLabel, selection: $destination) {
            ForEach(AppModel.CaptureDestination.allCases) { option in
                Label(option.menuTitle, systemImage: option.captureSymbol).tag(option)
            }
        }
        .pickerStyle(.menu)
        .fixedSize()
        .accessibilityHint(destination.hint)
    }
}

/// The ⌘N sheet and floating Capture window share the same save action and destination choices: a native sheet
/// layout with the text first, the destination as an explicit picker under it, then Cancel and the default
/// action at the bottom trailing edge. Return (or ⌘↩) commits; Escape cancels.
struct CaptureForm: View {
    enum Style { case sheet, window }

    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let style: Style
    @State private var text = ""
    @State private var destination = AppModel.CaptureDestination.task
    @State private var captureError: String?
    @State private var showVaultReview = false
    @FocusState private var focused: Bool

    private var isEmpty: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// The sheet's width; the Capture window takes the same.
    static let width: CGFloat = 480

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s4) {
            // A sheet has no title bar; the Capture window shows "Capture" in its own.
            if style == .sheet {
                Text("Quick Capture")
                    .font(TextRole.bodyStrong.font)
                    .foregroundStyle(Theme.ink)
                    .accessibilityAddTraits(.isHeader)
            }
            TextField(destination.fieldLabel, text: $text, prompt: Text(destination.fieldPrompt), axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .labelsHidden()
                .lineLimit(4...8)
                .focused($focused)
                .onSubmit(commit)
                .onKeyPress(keys: [.return], phases: .down) { press in
                    guard press.modifiers.contains(.command) else { return .ignored }
                    commit()
                    return .handled
                }
                .accessibilityLabel(destination.fieldLabel)
            VStack(alignment: .leading, spacing: Space.s1Half) {
                CaptureDestinationPicker(destination: $destination)
                Text(destination.hint)
                    .font(TextRole.bodySmall.font)
                    .foregroundStyle(Theme.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let captureError { ReasonNote(captureError, tone: .danger) }
            HStack(spacing: Space.s2) {
                Spacer(minLength: 0)
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(destination.commitTitle, action: commit)
                    .buttonStyle(.primary)
                    .keyboardShortcut(.defaultAction)
                    .disabled(isEmpty)
                    .help(destination.needsReview ? "Review the note before it is saved (Return)" : "Capture (Return)")
            }
            .padding(.top, Space.s2)
        }
        .padding(Space.s5)
        .frame(width: Self.width)
        .background(Theme.surfaceOverlay)
        .onAppear { focused = true }
        .sheet(isPresented: $showVaultReview) {
            VaultNoteReviewSheet(
                source: destination == .quickNotes ? .quickNotes : .inbox, draft: text,
                onDraftChange: { text = $0 }
            ) {
                text = ""
                captureError = nil
                dismiss()
            }
        }
    }

    private func commit() {
        if destination.needsReview {
            showVaultReview = true
            return
        }
        switch model.capture(text, to: destination) {
        case .captured:
            text = ""
            captureError = nil
            dismiss()
        case .rejected(let why):
            captureError = why
        }
    }
}
