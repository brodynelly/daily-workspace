import DailyCore
import SwiftUI

enum QuickPanelChatStorage {
    static func caption(saving: Bool, error: String?) -> String {
        // Archive errors are whole sentences (a failed save or delete), so show them as they are.
        if let error { return error }
        return saving ? "Chats are saved on this Mac" : "Chats stay until the app quits"
    }
}

/// Observe the archive itself: a disk failure can arrive after the answer finished.
struct QuickPanelChatStorageCaption: View {
    @ObservedObject var archive: ConversationArchive
    let saving: Bool

    var body: some View {
        Text(QuickPanelChatStorage.caption(saving: saving, error: archive.storageError))
            .panelText(.caption)
            .foregroundStyle(PascalInk.tertiary)
            .lineLimit(1)
            .help(archive.storageError ?? "Settings → AI → Agent")
    }
}
