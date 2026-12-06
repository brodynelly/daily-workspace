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
        VStack(alignment: .leading, spacing: Space.s4) {
            controls
            list
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
                .surface(Theme.codeBackground, edge: Theme.edge, radius: Radius.lg)
                .elevation(.e100)
        }
        .padding(Space.s5)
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

    /// Filters, line count and actions wrap independently when the window narrows.
    private var controls: some View {
        VStack(alignment: .leading, spacing: Space.s2) {
            ChipFlow(spacing: Space.s3) {
                PillTabs(
                    options: DebugLogEntry.Level.allCases, selection: $minimum,
                    title: { $0 == .debug ? "All" : "\($0.title)+" },
                    help: { $0 == .debug ? "Show every line" : "Show \($0.title.lowercased()) and above" })
                categoryPicker
                SearchField("Search the log", text: $query)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Space.s3) {
                    countView
                    Spacer(minLength: Space.s2)
                    actions
                }
                VStack(alignment: .leading, spacing: Space.s2) {
                    countView
                    ChipFlow(spacing: Space.s3) { actions }
                }
            }
        }
    }

    private var countView: some View {
        Text(countLine)
            .textRole(.caption, lineBox: false)
            .monospacedDigit()
            .foregroundStyle(Theme.inkMuted)
            .fixedSize()
    }

    private var countLine: String {
        let shown = visible.count
        let kept = log.entries.count
        return shown == kept ? "\(kept) lines" : "\(shown) of \(kept) lines"
    }

    private var categoryPicker: some View {
        Picker("Category", selection: $category) {
            Text(Self.allCategories).tag(Self.allCategories)
            ForEach(Array(Set(log.entries.map(\.category))).sorted(), id: \.self) { Text($0).tag($0) }
        }
        .labelsHidden()
        .fixedSize()
        .help("Show one category")
    }

    @ViewBuilder private var actions: some View {
        Toggle("Follow", isOn: $followsEnd)
            .controlSize(.small)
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
        .controlSize(.small)
        .help("Also keep the log in ~/.config/daily-workspace/logs/debug.log (rotated at 5 MB)")
        Button("Copy", action: copy)
            .buttonStyle(.workspace(.soft, size: .small))
            .disabled(visible.isEmpty)
        Button("Clear", action: log.clear)
            .buttonStyle(.workspace(.soft, size: .small))
            .disabled(log.entries.isEmpty)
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
                    DebugLogRow(entry: entry)
                        .id(entry.id)
                        .listRowBackground(Color.clear)
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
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

/// One log line in aligned columns: time, level, category, then the message.
private struct DebugLogRow: View {
    let entry: DebugLogEntry

    /// Column widths, so every line's message starts at the same place.
    private static let timeWidth: CGFloat = 116
    private static let levelWidth: CGFloat = 64
    private static let categoryWidth: CGFloat = 112

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.s2) {
            Text(entry.date.formatted(.dateTime.hour().minute().second().secondFraction(.fractional(3))))
                .textRole(.monoCaption, lineBox: false)
                .monospacedDigit()
                .foregroundStyle(Theme.inkMuted)
                .frame(width: Self.timeWidth, alignment: .leading)
            StatusBadge(entry.level.title, tone: Self.tone(entry.level))
                .frame(width: Self.levelWidth, alignment: .leading)
            Text(verbatim: entry.category)
                .textRole(.monoCaption, lineBox: false)
                .foregroundStyle(Theme.inkMuted)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(width: Self.categoryWidth, alignment: .leading)
                .help(entry.category)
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
