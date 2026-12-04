import Darwin
import Foundation

/// A process seen through `proc_pidinfo`: pid, parent, start time (to defeat pid reuse) and short name.
public struct ProcessInfoSnapshot: Equatable, Sendable {
    public var pid: Int32
    public var parentPID: Int32
    public var startMicros: Int64
    public var name: String
}

/// Answers "is this exact process still alive?" Injected into the merge so tests need no real processes.
public protocol ProcessLiveness {
    func snapshot(pid: Int32) -> ProcessInfoSnapshot?
}

extension ProcessLiveness {
    /// Alive only when the pid exists and started within a second of `startMicros`.
    public func isAlive(pid: Int32, startMicros: Int64) -> Bool {
        guard pid > 0, let info = snapshot(pid: pid) else { return false }
        return abs(info.startMicros - startMicros) <= 1_000_000
    }
}

public struct SystemProcesses: ProcessLiveness {
    public init() {}

    public func snapshot(pid: Int32) -> ProcessInfoSnapshot? {
        guard pid > 0 else { return nil }
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        let name = withUnsafeBytes(of: info.pbi_comm) { buffer in
            String(bytes: buffer.prefix { $0 != 0 }, encoding: .utf8) ?? ""
        }
        return ProcessInfoSnapshot(
            pid: pid, parentPID: Int32(info.pbi_ppid),
            startMicros: Int64(info.pbi_start_tvsec) * 1_000_000 + Int64(info.pbi_start_tvusec), name: name)
    }

    public func executablePath(pid: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        return String(bytes: buffer.prefix(Int(length)).map { UInt8(bitPattern: $0) }, encoding: .utf8)
    }
}

public enum HostResolver {
    static let shells: Set<String> = ["sh", "bash", "zsh", "dash", "fish", "env", "timeout", "nohup"]

    /// Walks up from a hook's parent past shells to the process that ran the hook (the agent).
    /// Returns nil when the chain is broken or leaves the user's processes (launchd, pid 1).
    public static func agentProcess(
        startingAt pid: Int32, processes: ProcessLiveness, maxDepth: Int = 6
    ) -> ProcessInfoSnapshot? {
        var current = pid
        for _ in 0..<maxDepth {
            guard current > 1, let info = processes.snapshot(pid: current) else { return nil }
            if !shells.contains(info.name) { return info }
            current = info.parentPID
        }
        return nil
    }

    /// A process whose parent is launchd is a daemon or app-launched server (Codex app-server, the
    /// OpenCode service), which can host many sessions; anything started from a terminal hosts one.
    public static func cardinality(of info: ProcessInfoSnapshot) -> HostCardinality {
        info.parentPID <= 1 ? .many : .one
    }
}
