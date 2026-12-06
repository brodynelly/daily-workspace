import DailyCore
import Foundation

/// The Debug Log window's source: every line this app logs through `Log` since launch, kept (redacted) in
/// `Log.buffer`, the last 5,000. Private values are `<private>` before a line exists (`LogMessage`).
///
/// It looks for new lines twice a second, only while the window is open or the optional log file is on
/// (`debugLogToFile`, off by default). Nothing is sent anywhere.
@MainActor
final class DebugLogCenter: ObservableObject {
    @Published private(set) var entries: [DebugLogEntry] = []

    let buffer: DebugLogBuffer
    private let file: DebugLogFile?
    private let fileWrites = DispatchQueue(label: "app.dailyworkspace.debug-log", qos: .utility)
    private var viewers = 0
    private var writesFile = false
    /// The newest entry already written to the file.
    private var writtenID = 0
    private var task: Task<Void, Never>?

    init(buffer: DebugLogBuffer = Log.buffer, file: DebugLogFile?) {
        self.buffer = buffer
        self.file = file
    }

    /// The window opened (or closed): watch while anyone looks.
    func viewerAppeared() {
        viewers += 1
        updateWatching()
    }

    func viewerDisappeared() {
        viewers = max(0, viewers - 1)
        updateWatching()
    }

    /// Keep a copy in `logs/debug.log` while on. Only lines logged after it is turned on are written.
    func setWritesFile(_ on: Bool) {
        let on = on && file != nil
        if on && !writesFile { writtenID = buffer.entries.last?.id ?? 0 }
        writesFile = on
        updateWatching()
    }

    func clear() {
        buffer.clear()
        entries = []
    }

    /// Takes in what is new. The loop calls it; tests call it directly.
    func refresh() {
        let all = buffer.entries
        if all.last?.id != entries.last?.id || all.count != entries.count { entries = all }
        guard writesFile, let file else { return }
        let new = all.filter { $0.id > writtenID }
        guard let last = new.last else { return }
        writtenID = last.id
        let lines = new.map(\.line)
        fileWrites.async {
            do {
                try file.append(lines)
            } catch {
                // Not through `Log`: a failing file would log a line that fails to be written again.
                NSLog("Daily Workspace: the debug log file could not be written (%@)", Log.code(error))
            }
        }
    }

    private func updateWatching() {
        let active = viewers > 0 || writesFile
        if active, task == nil {
            task = Task { [weak self] in
                while !Task.isCancelled {
                    self?.refresh()
                    try? await Task.sleep(for: .milliseconds(500))
                }
            }
        } else if !active {
            task?.cancel()
            task = nil
        }
    }
}
