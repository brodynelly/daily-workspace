import SwiftUI

/// Where you left off on this project: its latest reviewed restart record (decision, next exact action and the
/// files it was based on), ruled off like the detail's other sections. `RestartPanel` (Assistant) draws the
/// record and owns its title, draft flow and review; this wrapper only places it in the project detail.
struct ProjectRestartSection: View {
    let slug: String

    var body: some View {
        RestartPanel(slug: slug, embedded: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
