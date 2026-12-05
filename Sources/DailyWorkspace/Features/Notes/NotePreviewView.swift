import SwiftUI

/// A live Markdown preview beside the editor, at the editor's text size and in a readable column, on the muted
/// surface so it reads as the rendered copy, not a second editor. It only draws the note's text (the shared
/// `MarkdownBlocksView`, with the editor's heading sizes and the note's front matter); it never edits it.
/// While typing, the preview follows the text after a short pause instead of re-rendering on every keystroke.
struct NotePreviewView: View {
    let text: String
    @State private var shown: String?

    var body: some View {
        ScrollView {
            MarkdownBlocksView(
                shown ?? text, baseSize: MarkdownStyler.baseSize, headings: .document, frontMatter: true,
                lineSpacing: 3
            )
            .frame(maxWidth: ReadableColumn.lineWidth, alignment: .leading)
            .padding(.horizontal, ReadableColumn.minimumInset)
            .padding(.vertical, ReadableColumn.verticalInset)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.surfaceMuted)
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
