import SwiftUI

/// A live reading view beside the editor, at the editor's text size and in a readable column. Obsidian links,
/// embeds, callouts and comments read as they would when published (`MarkdownReading`). It only draws the note's
/// text through `MarkdownBlocksView`, with the editor's heading sizes and the note's front matter; it never edits it.
/// While typing, the preview follows the text after a short pause instead of re-rendering on every keystroke.
struct NotePreviewView: View {
    let text: String
    @State private var shown: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.s4) {
                Text("Preview")
                    .textRole(.caption)
                    .foregroundStyle(Theme.inkMuted)
                MarkdownBlocksView(
                    MarkdownReading.readable(shown ?? text), baseSize: MarkdownStyler.baseSize, headings: .document,
                    frontMatter: true, lineSpacing: 3, typeface: .playground
                )
            }
            .frame(maxWidth: ReadableColumn.lineWidth, alignment: .leading)
            .padding(.horizontal, ReadableColumn.minimumInset)
            .padding(.vertical, ReadableColumn.verticalInset)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.surfaceRaised)
        .accessibilityLabel("Markdown preview")
        .task(id: text) {
            if shown != nil {
                try? await Task.sleep(for: .milliseconds(150))
                guard !Task.isCancelled else { return }
            }
            shown = text
        }
    }
}
