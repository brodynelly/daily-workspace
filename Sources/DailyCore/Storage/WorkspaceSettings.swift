import Foundation

/// The network provider selected for Assistant turns. Credentials remain separate Keychain entries.
public enum AssistantProvider: String, Codable, CaseIterable, Sendable {
    case anthropic
    case openRouter

    public var title: String {
        switch self {
        case .anthropic: "Anthropic"
        case .openRouter: "OpenRouter"
        }
    }
}

/// Everything the app remembers between launches, saved as `settings.json`.
/// Missing keys fall back to defaults and unknown keys are ignored, so the file can be edited by hand.
public struct WorkspaceSettings: Codable, Equatable {
    /// Security-scoped bookmark of the chosen vault folder.
    public var vaultBookmark: Data?
    /// The vault's path when last opened. For people reading the file; the app opens the bookmark.
    public var vaultPath: String?
    /// Where the daily-note location comes from. Defaults to the vault's Obsidian settings.
    public var dailyNoteSource: DailyNoteSource
    public var dailyFolder: String
    public var dailyFilename: String
    public var caretPreset: CaretPreset
    public var showNotePreview: Bool
    public var recentNotes: [String]
    /// Off until the user turns the Assistant on. While off, nothing is sent to an AI provider.
    public var assistantEnabled: Bool
    public var assistantProvider: AssistantProvider
    /// The Anthropic model ID the Assistant asks. Blank means the default.
    public var assistantModel: String
    /// The OpenRouter model ID. Kept separately so changing providers does not send an ID to the wrong API.
    public var openRouterModel: String
    /// Limits and tool choices for the Assistant's tool loop. See `AssistantRuntimeSettings`.
    public var assistantRuntime: AssistantRuntimeSettings
    /// Saved chats, memory, routines and vault-write approval for the durable Assistant. See `AgentSettings`.
    public var agent: AgentSettings
    /// The Sentinel's sweep, digest, quiet-hour and token limits. Only a person changes them. See `SentinelSettings`.
    public var sentinel: SentinelSettings
    /// External Mail access requires explicit opt-in.
    public var mailEnabled: Bool
    /// Quick Panel clipboard access requires explicit opt-in.
    public var quickPanelClipboardEnabled: Bool
    /// Quick Panel terminal border integration requires explicit opt-in.
    public var quickPanelTerminalBorderEnabled: Bool
    /// Quick Panel zoom per view, keyed by route name; missing views use 1.0.
    public var quickPanelZoom: [String: Double]
    /// User bindings keyed by stable command ID. Missing IDs use the catalog's defaults.
    public var shortcutOverrides: [String: ShortcutOverride]
    /// The first-launch setup was finished or skipped. A file from before setup existed has no key and reads as
    /// false; an install that already has a vault never sees setup anyway.
    public var onboardingCompleted: Bool
    /// Help › Debug Log also keeps a copy in `logs/debug.log`. Off by default.
    public var debugLogToFile: Bool
    /// The app's mark and name at the head of the sidebar. Hidden by default (owner decision 2026-12-05).
    public var showSidebarBrand: Bool

    public static let defaultAssistantModel = "claude-opus-5-5"
    /// DeepSeek through OpenRouter: the owner's cheap default (2026-12-06), and a model Luuna's agent profile offers.
    public static let defaultOpenRouterModel = "deepseek/deepseek-v4-flash"

    public init(
        vaultBookmark: Data? = nil,
        vaultPath: String? = nil,
        dailyNoteSource: DailyNoteSource = .obsidian,
        dailyFolder: String = "",
        dailyFilename: String = "YYYY-MM-DD",
        caretPreset: CaretPreset = .glide,
        showNotePreview: Bool = false,
        recentNotes: [String] = [],
        assistantEnabled: Bool = false,
        assistantProvider: AssistantProvider = .openRouter,
        assistantModel: String = WorkspaceSettings.defaultAssistantModel,
        openRouterModel: String = WorkspaceSettings.defaultOpenRouterModel,
        mailEnabled: Bool = false,
        quickPanelClipboardEnabled: Bool = false,
        quickPanelTerminalBorderEnabled: Bool = false,
        quickPanelZoom: [String: Double] = [:],
        shortcutOverrides: [String: ShortcutOverride] = [:],
        assistantRuntime: AssistantRuntimeSettings = AssistantRuntimeSettings(),
        agent: AgentSettings = AgentSettings(),
        sentinel: SentinelSettings = SentinelSettings(),
        onboardingCompleted: Bool = false,
        debugLogToFile: Bool = false,
        showSidebarBrand: Bool = false
    ) {
        self.vaultBookmark = vaultBookmark
        self.vaultPath = vaultPath
        self.dailyNoteSource = dailyNoteSource
        self.dailyFolder = dailyFolder
        self.dailyFilename = dailyFilename
        self.caretPreset = caretPreset
        self.showNotePreview = showNotePreview
        self.recentNotes = recentNotes
        self.assistantEnabled = assistantEnabled
        self.assistantProvider = assistantProvider
        self.assistantModel = assistantModel
        self.openRouterModel = openRouterModel
        self.mailEnabled = mailEnabled
        self.quickPanelClipboardEnabled = quickPanelClipboardEnabled
        self.quickPanelTerminalBorderEnabled = quickPanelTerminalBorderEnabled
        self.quickPanelZoom = quickPanelZoom
        self.shortcutOverrides = shortcutOverrides
        self.assistantRuntime = assistantRuntime.validated
        self.agent = agent.validated
        self.sentinel = sentinel.validated
        self.onboardingCompleted = onboardingCompleted
        self.debugLogToFile = debugLogToFile
        self.showSidebarBrand = showSidebarBrand
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let fallback = WorkspaceSettings()
        vaultBookmark = try c.decodeIfPresent(Data.self, forKey: .vaultBookmark)
        vaultPath = try c.decodeIfPresent(String.self, forKey: .vaultPath)
        // An unknown source (a typo, or one from a newer version) falls back to the Obsidian settings.
        dailyNoteSource =
            (try? c.decodeIfPresent(DailyNoteSource.self, forKey: .dailyNoteSource)) ?? fallback.dailyNoteSource
        dailyFolder = try c.decodeIfPresent(String.self, forKey: .dailyFolder) ?? fallback.dailyFolder
        dailyFilename = try c.decodeIfPresent(String.self, forKey: .dailyFilename) ?? fallback.dailyFilename
        // An unknown preset name (a typo, or one from a newer version) keeps the rest of the file usable.
        caretPreset = (try? c.decodeIfPresent(CaretPreset.self, forKey: .caretPreset)) ?? fallback.caretPreset
        showNotePreview = try c.decodeIfPresent(Bool.self, forKey: .showNotePreview) ?? fallback.showNotePreview
        recentNotes = try c.decodeIfPresent([String].self, forKey: .recentNotes) ?? fallback.recentNotes
        // A value of the wrong type keeps the Assistant off rather than making the whole file unreadable.
        assistantEnabled =
            (try? c.decodeIfPresent(Bool.self, forKey: .assistantEnabled)) ?? fallback.assistantEnabled
        assistantProvider =
            (try? c.decodeIfPresent(AssistantProvider.self, forKey: .assistantProvider)) ?? fallback.assistantProvider
        assistantModel = (try? c.decodeIfPresent(String.self, forKey: .assistantModel)) ?? fallback.assistantModel
        openRouterModel = (try? c.decodeIfPresent(String.self, forKey: .openRouterModel)) ?? fallback.openRouterModel
        // A malformed runtime block keeps the defaults; its own decoder clamps each value.
        assistantRuntime =
            (try? c.decodeIfPresent(AssistantRuntimeSettings.self, forKey: .assistantRuntime))
            ?? fallback.assistantRuntime
        agent = (try? c.decodeIfPresent(AgentSettings.self, forKey: .agent)) ?? fallback.agent
        sentinel = (try? c.decodeIfPresent(SentinelSettings.self, forKey: .sentinel)) ?? fallback.sentinel
        // Malformed consent values cannot opt into external sources or integrations.
        mailEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .mailEnabled)) ?? fallback.mailEnabled
        quickPanelClipboardEnabled =
            (try? c.decodeIfPresent(Bool.self, forKey: .quickPanelClipboardEnabled))
            ?? fallback.quickPanelClipboardEnabled
        quickPanelTerminalBorderEnabled =
            (try? c.decodeIfPresent(Bool.self, forKey: .quickPanelTerminalBorderEnabled))
            ?? fallback.quickPanelTerminalBorderEnabled
        quickPanelZoom = (try? c.decodeIfPresent([String: Double].self, forKey: .quickPanelZoom)) ?? [:]
        // A malformed individual binding must not discard unrelated settings or healthy shortcuts.
        if let overrides = try? c.nestedContainer(keyedBy: ShortcutIDKey.self, forKey: .shortcutOverrides) {
            var decoded: [String: ShortcutOverride] = [:]
            for key in overrides.allKeys {
                if let value = try? overrides.decode(ShortcutOverride.self, forKey: key) {
                    decoded[key.stringValue] = value
                }
            }
            shortcutOverrides = decoded
        } else {
            shortcutOverrides = [:]
        }
        // A value of the wrong type reads as not completed; setup still appears only while no vault is chosen.
        onboardingCompleted =
            (try? c.decodeIfPresent(Bool.self, forKey: .onboardingCompleted)) ?? fallback.onboardingCompleted
        debugLogToFile = (try? c.decodeIfPresent(Bool.self, forKey: .debugLogToFile)) ?? false
        showSidebarBrand = (try? c.decodeIfPresent(Bool.self, forKey: .showSidebarBrand)) ?? false
    }
}

private struct ShortcutIDKey: CodingKey {
    let stringValue: String
    init(stringValue: String) { self.stringValue = stringValue }
    var intValue: Int? { nil }
    init?(intValue: Int) { return nil }
}

/// JSON persistence for `WorkspaceSettings`. A corrupt file is moved aside, never overwritten silently.
public struct SettingsPersistence {
    public let url: URL

    public init(url: URL) {
        self.url = url
    }

    /// The saved settings, or nil when none exist yet. A file that is not valid settings JSON is renamed
    /// to `settings.corrupt-<time>.json` and nil is returned; if it cannot be renamed, this throws.
    public func load() throws -> WorkspaceSettings? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let data = try Data(contentsOf: url)
        do {
            return try JSONDecoder().decode(WorkspaceSettings.self, from: data)
        } catch {
            let aside = url.deletingLastPathComponent().appendingPathComponent(
                "settings.corrupt-\(Int(Date().timeIntervalSince1970)).json")
            try FileManager.default.moveItem(at: url, to: aside)
            return nil
        }
    }

    public func save(_ settings: WorkspaceSettings) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(settings).write(to: url, options: .atomic)
    }
}
