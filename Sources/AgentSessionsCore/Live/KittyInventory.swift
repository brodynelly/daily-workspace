import Foundation

/// Kitty windows and their foreground pids, from the main Kitty instance's `kitty @ ls`. Used only
/// to say which window a session's process is in; quick-access instances are skipped like
/// `549-kittyMainSocket.sh` does.
public enum KittyInventory {
    public static let kittyBinary = "/Applications/kitty.app/Contents/MacOS/kitty"

    public static func windows(timeout: TimeInterval = 3) -> [TerminalWindow]? {
        guard let socket = mainSocket(), let data = run([kittyBinary, "@", "--to", "unix:\(socket)", "ls"], timeout)
        else { return nil }
        return parse(data)
    }

    static func mainSocket() -> String? {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: "/tmp") else { return nil }
        let processes = SystemProcesses()
        for name in names.sorted() where name.hasPrefix("kitty-") {
            guard let pid = Int32(name.dropFirst(6)), processes.executablePath(pid: pid) == kittyBinary else {
                continue
            }
            return "/tmp/" + name
        }
        return nil
    }

    public static func parse(_ data: Data) -> [TerminalWindow]? {
        guard let osWindows = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else { return nil }
        var windows: [TerminalWindow] = []
        for osWindow in osWindows {
            let osFocused = JSONValues.bool(osWindow["is_focused"])
            for tab in osWindow["tabs"] as? [[String: Any]] ?? [] {
                let tabFocused = osFocused && JSONValues.bool(tab["is_focused"])
                for window in tab["windows"] as? [[String: Any]] ?? [] {
                    guard let id = JSONValues.optionalInt(window["id"]), id > 0 else { continue }
                    let pids = (window["foreground_processes"] as? [[String: Any]] ?? []).compactMap {
                        JSONValues.optionalInt($0["pid"]).map { Int32(truncatingIfNeeded: $0) }
                    }
                    windows.append(
                        TerminalWindow(
                            surface: .kitty, windowID: UInt64(id), foregroundPIDs: pids,
                            focused: tabFocused && JSONValues.bool(window["is_focused"])))
                }
            }
        }
        return windows
    }

    static func run(_ argv: [String], _ timeout: TimeInterval) -> Data? {
        guard let output = ChildProcess.run(argv, timeout: timeout, maxBytes: 16 << 20), output.status == 0 else {
            return nil
        }
        return output.data
    }
}
