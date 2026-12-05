import AppKit
import DailyCore
import SwiftUI

/// Help › Debug Log (⌥⌘L): this app's own log, live. Filters by lowest level, category and text; Copy puts the
/// visible lines on the clipboard; Clear empties the window (the system log keeps its copy). "Write to file" keeps
/// a copy in `~/.config/daily-workspace/logs/debug.log`, rotated at 5 MB, off by default. Messages are redacted
/// before they are kept, and private values appear as `<private>`.
struct DebugLogView: View {
    @EnvironmentObject private var log: DebugLogCenter
    @EnvironmentObject private var preferences: Preferences
    @State private var minimum: DebugLogEntry.Level = .info
    @State private var category = DebugLogView.allCategories
    @State private var query = ""
    @State private var followsEnd = true

    static let allCategories = "All categories"

    var body: some View {
        VStack(spacing: 0) {
            controls
                .padding(.horizontal, Space.s4)
                .padding(.vertical, Space.s2)
            Divider()
            list
        }
        .background(Theme.surface)
        .onAppear {
            log.setWritesFile(preferences.debugLogToFile)
            log.viewerAppeared()
        }
        .onDisappear { log.viewerDisappeared() }
    }

    private var visible: [DebugLogEntry] {
        DebugLogFilter(minimum: minimum, category: category == Self.allCategories ? nil : category, query: query)
            .apply(log.entries)
    }

    private var controls: some View {
        HStack(spacing: Space.s3) {
            Picker("Level", selection: $minimum) {
                ForEach(DebugLogEntry.Level.allCases, id: \.self) { level in
                    Text(level == .debug ? "Everything" : "\(level.title) and above").tag(level)
                }
            }
            .labelsHidden()
            .fixedSize()
            .help("Lowest level shown")
            Picker("Category", selection: $category) {
                Text(Self.allCategories).tag(Self.allCategories)
                ForEach(Array(Set(log.entries.map(\.category))).sorted(), id: \.self) { Text($0).tag($0) }
            }
            .labelsHidden()
            .fixedSize()
            SearchField("Search the log", text: $query)
            Toggle("Follow", isOn: $followsEnd)
                .help("Keep the newest line in view")
            Toggle(
                "Write to file",
                isOn: Binding(
                    get: { preferences.debugLogToFile },
                    set: {
                        preferences.debugLogToFile = $0
                        log.setWritesFile($0)
                    })
            )
            .help("Also keep the log in ~/.config/daily-workspace/logs/debug.log (rotated at 5 MB)")
            Button("Copy", action: copy)
                .disabled(visible.isEmpty)
            Button("Clear", action: log.clear)
                .disabled(log.entries.isEmpty)
        }
        .controlSize(.small)
    }

    @ViewBuilder
    private var list: some View {
        let rows = visible
        if rows.isEmpty {
            Text(log.entries.isEmpty ? "Nothing logged yet." : "No lines match.")
                .textRole(.bodySmall, lineBox: false)
                .foregroundStyle(Theme.inkMuted)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollViewReader { proxy in
                List(rows) { entry in
                    DebugLogRow(entry: entry).id(entry.id)
                }
                .listStyle(.plain)
                .onChange(of: rows.last?.id) { _, last in
                    guard followsEnd, let last else { return }
                    proxy.scrollTo(last, anchor: .bottom)
                }
            }
        }
    }

    private func copy() {
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(visible.map(\.line).joined(separator: "\n"), forType: .string)
    }
}

/// One log line: time, level, category, then the message.
private struct DebugLogRow: View {
    let entry: DebugLogEntry

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.s2) {
            Text(entry.date.formatted(.dateTime.hour().minute().second().secondFraction(.fractional(3))))
                .textRole(.monoCaption, lineBox: false)
                .foregroundStyle(Theme.inkMuted)
            StatusBadge(entry.level.title, tone: Self.tone(entry.level))
            Text(verbatim: entry.category)
                .textRole(.monoCaption, lineBox: false)
                .foregroundStyle(Theme.inkMuted)
            Text(verbatim: entry.message)
                .textRole(.mono, lineBox: false)
                .foregroundStyle(Theme.ink)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }

    static func tone(_ level: DebugLogEntry.Level) -> Tone {
        switch level {
        case .debug, .info: return .neutral
        case .notice: return .active
        case .error, .fault: return .danger
        }
    }
}

/// What the window shows of the kept entries.
struct DebugLogFilter: Equatable {
    var minimum: DebugLogEntry.Level
    var category: String?
    var query: String

    func apply(_ entries: [DebugLogEntry]) -> [DebugLogEntry] {
        let needle = query.trimmingCharacters(in: .whitespaces)
        return entries.filter { entry in
            entry.level >= minimum && (category.map { entry.category == $0 } ?? true)
                && (needle.isEmpty || entry.message.localizedCaseInsensitiveContains(needle)
                    || entry.category.localizedCaseInsensitiveContains(needle))
        }
    }
}
