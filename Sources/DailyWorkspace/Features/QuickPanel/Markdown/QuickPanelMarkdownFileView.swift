import SwiftUI

/// The Files route's rendered Markdown file, under the row's title in the detail pane (already a scroll view).
/// Until the file is read, and when it is refused, the pane says which state it is in, never "nothing here".
struct QuickPanelMarkdownFileView: View {
    let path: String
    /// The selected vault, whose read policy applies when the file lies inside it.
    let vaultRoot: URL?
    @StateObject private var loader = QuickPanelMarkdownFileLoader()
    private typealias Ink = PascalInk

    var body: some View {
        Group {
            if case .text(let text) = loader.state {
                QuickPanelMarkdownDocumentView(text: text, embedded: true)
            } else {
                Text(loader.state.message)
                    .panelText(.callout)
                    .foregroundStyle(loader.state.isRefusal ? Ink.notice : Ink.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .task(id: (vaultRoot?.path ?? "") + "\n" + path) {
            await loader.load(path: path, vaultRoot: vaultRoot)
        }
    }
}
