import SwiftUI

/// The open note. The editor is the page: it fills the width and height, its text in a centred readable column
/// (`ReadableColumn`), with the preview beside it when room allows. Above it, the conflict banner or a status message, and
/// why a note opens read-only; below it, a quiet status bar with the note's whole vault-relative path, its length
/// and its save status.
struct NoteEditorPane: View {
    let splitPreview: Bool
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var preferences: Preferences
    @EnvironmentObject private var document: NoteDocument

    var body: some View {
        VStack(spacing: 0) {
            if document.isConflict {
                ConflictBanner()
                Hairline()
            } else if let message = document.message {
                NoteMessageBar(message: message)
                Hairline()
            }
            if let reason = document.readOnlyReason {
                NoteMessageBar(message: reason, systemImage: "lock")
                Hairline()
            }
            // An HStack, not an HSplitView: a split view at the top edge is extended under the toolbar, which would
            // hide the note's first lines behind it.
            HStack(spacing: 0) {
                if !preferences.showNotePreview || splitPreview {
                    MarkdownEditor(
                        text: Binding(get: { document.text }, set: { document.userEdited($0) }),
                        documentID: document.url,
                        isEditable: !document.isReadOnly,
                        preset: preferences.caretPreset,
                        reduceMotion: model.systemReduceMotion
                    )
                    .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
                }
                if preferences.showNotePreview {
                    if splitPreview { VerticalHairline() }
                    NotePreviewView(text: document.text)
                        .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Hairline()
            NoteStatusBar(
                path: document.relativePath ?? "", characters: document.text.count, state: document.saveState,
                readOnly: document.isReadOnly)
        }
    }
}

/// Why the last action on the open note did not happen (another note could not open, a save is pending), as a
/// quiet line above the editor.
struct NoteMessageBar: View {
    let message: String
    var systemImage = "info.circle"

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.s2) {
            Image(systemName: systemImage)
                .iconRole(.inline)
                .foregroundStyle(Theme.inkMuted)
                .accessibilityHidden(true)
            Text(message)
                .foregroundStyle(Theme.inkBody)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
        .textRole(.bodySmall, lineBox: false)
        .padding(.horizontal, Space.s4)
        .padding(.vertical, Space.s2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surfaceMuted)
        .accessibilityElement(children: .combine)
    }
}

/// The editor's status bar: the note's path whole (selectable, wrapping rather than cut, and the tooltip), its
/// character count in tabular figures, and its save status ("Read only" for a note that cannot be saved).
struct NoteStatusBar: View {
    let path: String
    let characters: Int
    let state: NoteDocument.SaveState
    var readOnly = false

    var body: some View {
        // One line when the whole path fits beside the count and status; otherwise the path gets its own line.
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: Space.s4) {
                pathText.fixedSize()
                Spacer(minLength: Space.s4)
                details
            }
            VStack(alignment: .leading, spacing: Space.sHalf) {
                pathText
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                HStack(alignment: .firstTextBaseline, spacing: Space.s4) { details }
            }
        }
        .textRole(.caption, lineBox: false)
        .foregroundStyle(Theme.inkMuted)
        .padding(.horizontal, Space.s4)
        .padding(.vertical, Space.s2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface)
    }

    private var pathText: some View {
        Text(verbatim: path)
            .textRole(.monoCaption, lineBox: false)
            .textSelection(.enabled)
            .help(path)
            .accessibilityLabel("Path")
            .accessibilityValue(path)
    }

    @ViewBuilder private var details: some View {
        Text(Self.characterCount(characters))
            .monospacedDigit()
            .fixedSize()
        if readOnly {
            Text("Read only").fixedSize()
        } else {
            SaveStatusLabel(state: state)
        }
    }

    static func characterCount(_ count: Int) -> String {
        count == 1 ? "1 character" : "\(count.formatted()) characters"
    }
}
