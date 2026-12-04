import Darwin
import Foundation

/// Runs a helper (`zstd`, `kitty @ ls`) with `posix_spawn` and `waitpid`. Foundation's
/// `Process.waitUntilExit` waits on a run loop and added a fixed delay per child, which made a full scan
/// of compressed Codex rollouts take 17 s instead of under one.
enum ChildProcess {
    struct Output {
        var status: Int32
        var data: Data
    }

    /// stdin and stderr go to /dev/null. The child is killed at `timeout` or past `maxBytes` of output,
    /// and then nil is returned. `argv[0]` must be an absolute path; no shell is involved.
    static func run(_ argv: [String], timeout: TimeInterval, maxBytes: Int) -> Output? {
        guard let executable = argv.first, executable.hasPrefix("/") else { return nil }
        var fds: [Int32] = [0, 0]
        guard pipe(&fds) == 0 else { return nil }
        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_adddup2(&actions, fds[1], 1)
        posix_spawn_file_actions_addopen(&actions, 2, "/dev/null", O_WRONLY, 0)
        posix_spawn_file_actions_addclose(&actions, fds[0])
        posix_spawn_file_actions_addclose(&actions, fds[1])
        let arguments: [UnsafeMutablePointer<CChar>?] = argv.map { strdup($0) } + [nil]
        defer {
            for argument in arguments { free(argument) }
        }
        var pid: pid_t = 0
        let spawned = posix_spawn(&pid, executable, &actions, nil, arguments, environ)
        close(fds[1])
        guard spawned == 0 else {
            close(fds[0])
            return nil
        }
        let (data, complete) = drain(fds[0], pid: pid, deadline: Date().addingTimeInterval(timeout), maxBytes: maxBytes)
        close(fds[0])
        var status: Int32 = 0
        while waitpid(pid, &status, 0) < 0, errno == EINTR {}
        guard complete, status & 0x7F == 0 else { return nil }
        return Output(status: (status >> 8) & 0xFF, data: data)
    }

    /// Reads until EOF; on timeout or overflow kills the child and reports the output incomplete.
    private static func drain(_ descriptor: Int32, pid: pid_t, deadline: Date, maxBytes: Int) -> (Data, Bool) {
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 1 << 16)
        while true {
            var poller = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
            let waitMs = Int32(max(0, min(deadline.timeIntervalSinceNow, 3600)) * 1000)
            let ready = poll(&poller, 1, waitMs)
            if ready < 0, errno == EINTR { continue }
            guard ready > 0 else {
                kill(pid, SIGKILL)
                return (data, false)
            }
            let count = read(descriptor, &buffer, buffer.count)
            if count < 0, errno == EINTR { continue }
            guard count > 0 else { return (data, count == 0) }
            data.append(contentsOf: buffer[0..<count])
            if data.count > maxBytes {
                kill(pid, SIGKILL)
                return (data, false)
            }
        }
    }
}
