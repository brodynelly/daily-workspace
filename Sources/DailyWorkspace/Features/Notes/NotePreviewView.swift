import SwiftUI

/// A live Markdown preview beside the editor, on the muted surface in body ink. Blocks are parsed once per
/// change of `text` (debounced while typing, immediate on first show) rather than on every render, and only the
/// visible ones are laid out.
struct NotePreviewView: View {
    let text: String
    @State private var blocks: [AttributedString] = []

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Space.s3) {
                ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                    Text(block)
                        .textRole(.body, lineBox: false)
                        .foregroundStyle(Theme.inkBody)
                        .tint(Theme.accentText)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }
            }
            .padding(Space.s6)
        }
        .background(Theme.surfaceMuted)
        .accessibilityLabel("Markdown preview")
        .task(id: text) {
            if !blocks.isEmpty {
                try? await Task.sleep(for: .milliseconds(150))
                guard !Task.isCancelled else { return }
            }
            blocks = Self.parse(text)
        }
    }

    /// Paragraph blocks as full Markdown; a block that does not parse is shown as plain text.
    static func parse(_ text: String) -> [AttributedString] {
        text.components(separatedBy: "\n\n").map { block in
            (try? AttributedString(markdown: block, options: .init(interpretedSyntax: .full)))
                ?? AttributedString(block)
        }
    }
}
