import DailyCore
import Foundation
import XCTest

@testable import DailyWorkspace

/// Public-looking fixture content only; no snapshot ever fetches a real feed.
enum SnapshotFeed {
    static func seed(in directory: WorkspaceDirectory) throws {
        let sources = [
            FeedSource(id: "engineering", title: "Engineering notes", url: URL(string: "https://example.com/feed")!),
            FeedSource(id: "offline", title: "Research digest", url: URL(string: "https://example.com/offline")!),
        ]
        let settings = FeedSettings(sources: sources, interests: ["swift", "agents", "accessibility"])
        try JSONEncoder().encode(settings).write(to: directory.feedSettingsURL)
        let now = Date()
        let entries = [
            FeedEntry(
                id: "engineering|1", sourceID: "engineering", title: "Building reliable tools for desktop agents",
                link: URL(string: "https://example.com/agents"),
                summary: "Keep source identity, permission boundaries and recovery visible while work is in progress.",
                published: now.addingTimeInterval(-3600)),
            FeedEntry(
                id: "engineering|2", sourceID: "engineering", title: "SwiftUI accessibility in a resizable workspace",
                link: URL(string: "https://example.com/swiftui"),
                summary:
                    "A practical look at keyboard focus, readable columns and controls that adapt to small windows.",
                published: now.addingTimeInterval(-7200)),
        ]
        var state = FeedState()
        state.cache["engineering"] = FeedState.CachedSource(fetchedAt: now, entries: entries)
        state.saved = [entries[1]]
        state.read = [entries[1].id]
        try FeedPersistence(directory: directory).saveState(state)
    }
}

/// The view cancels its task when its offscreen window closes.
struct SnapshotLoadingFeed: FeedFetching {
    func fetch(_ url: URL) async throws -> Data {
        try await Task.sleep(for: .seconds(30))
        throw URLError(.timedOut)
    }
}
