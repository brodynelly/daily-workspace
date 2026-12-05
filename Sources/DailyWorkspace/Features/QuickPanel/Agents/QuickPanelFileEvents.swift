import CoreServices
import Foundation

/// FSEvents on one directory with per-file events. Claude Code rewrites its session registry files in
/// place (same inode), which a directory vnode watcher never sees; FSEvents with file events does.
/// Coalesces bursts by `latency` and delivers on the main queue. No polling.
@MainActor
final class QuickPanelFileEvents {
    /// Read in the nonisolated deinit, which runs after every other use has ended.
    nonisolated(unsafe) private var stream: FSEventStreamRef?
    private let path: String
    private let latency: CFTimeInterval
    private let handler: @MainActor () -> Void

    init(path: String, latency: CFTimeInterval = 0.15, handler: @escaping @MainActor () -> Void) {
        self.path = path
        self.latency = latency
        self.handler = handler
    }

    var isRunning: Bool { stream != nil }

    func start() {
        guard stream == nil, FileManager.default.fileExists(atPath: path) else { return }
        var context = FSEventStreamContext(
            version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil,
            copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, _, _, _, _ in
            guard let info else { return }
            let events = Unmanaged<QuickPanelFileEvents>.fromOpaque(info).takeUnretainedValue()
            MainActor.assumeIsolated { events.handler() }
        }
        let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer)
        guard
            let created = FSEventStreamCreate(
                nil, callback, &context, [path] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
                latency, flags)
        else { return }
        FSEventStreamSetDispatchQueue(created, .main)
        guard FSEventStreamStart(created) else {
            FSEventStreamInvalidate(created)
            FSEventStreamRelease(created)
            return
        }
        stream = created
    }

    func stop() {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }

    deinit {
        if let stream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
        }
    }
}
