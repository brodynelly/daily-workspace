import Foundation

extension WorkspaceDirectory {
    /// Feed sources and interests (`FeedSettings`). Read only; edited by hand.
    public var feedSettingsURL: URL { url.appendingPathComponent("feed.json") }
    /// The Feed page's cache, read marks and reading list (`FeedState`). App-written.
    public var feedStateURL: URL { url.appendingPathComponent("feed-state.json") }
}

/// What a Feed settings read produced. A missing file means the defaults are the intended state; an unreadable one
/// also falls back to the defaults, but the page says so.
public struct FeedSettingsRead: Equatable, Sendable {
    public var settings: FeedSettings
    public var isUnreadable: Bool

    public init(settings: FeedSettings, isUnreadable: Bool) {
        self.settings = settings
        self.isUnreadable = isUnreadable
    }
}

/// Where the Feed page keeps its settings and state. Settings are never written by the app; state is replaced
/// atomically, and a corrupt state file is moved aside rather than overwritten.
public protocol FeedPersisting: Sendable {
    func loadSettings() -> FeedSettingsRead
    func loadState() throws -> FeedState
    func saveState(_ state: FeedState) throws
}

public struct FeedPersistence: FeedPersisting {
    public let settingsURL: URL
    public let stateURL: URL

    public init(directory: WorkspaceDirectory) {
        settingsURL = directory.feedSettingsURL
        stateURL = directory.feedStateURL
    }

    public func loadSettings() -> FeedSettingsRead {
        guard FileManager.default.fileExists(atPath: settingsURL.path) else {
            return FeedSettingsRead(settings: .standard, isUnreadable: false)
        }
        do {
            let data = try Data(contentsOf: settingsURL)
            let settings = try JSONDecoder().decode(FeedSettings.self, from: data)
            return FeedSettingsRead(settings: settings, isUnreadable: false)
        } catch {
            return FeedSettingsRead(settings: .standard, isUnreadable: true)
        }
    }

    public func loadState() throws -> FeedState {
        guard FileManager.default.fileExists(atPath: stateURL.path) else { return FeedState() }
        let data = try Data(contentsOf: stateURL)
        do {
            return try Self.decoder.decode(FeedState.self, from: data)
        } catch {
            let aside = stateURL.deletingLastPathComponent()
                .appendingPathComponent("feed-state.corrupt-\(Int(Date().timeIntervalSince1970)).json")
            try FileManager.default.moveItem(at: stateURL, to: aside)
            return FeedState()
        }
    }

    public func saveState(_ state: FeedState) throws {
        try FileManager.default.createDirectory(
            at: stateURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Self.encoder.encode(state).write(to: stateURL, options: .atomic)
    }

    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }

    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
