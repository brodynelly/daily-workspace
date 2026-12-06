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
        let deadline = (DispatchTime.now() + max(0, timeout)).uptimeNanoseconds
        let data = drain(fds[0], deadline: deadline, maxBytes: maxBytes)
        close(fds[0])
        guard let data else {
            terminate(pid)
            return nil
        }
        guard let status = reap(pid, deadline: deadline), status & 0x7F == 0 else { return nil }
        return Output(status: (status >> 8) & 0xFF, data: data)
    }

    /// A helper can close stdout before it exits. Reaping shares the read deadline.
    private static func reap(_ pid: pid_t, deadline: UInt64) -> Int32? {
        var status: Int32 = 0
        while true {
            let waited = waitpid(pid, &status, WNOHANG)
            if waited == pid { return status }
            if waited < 0, errno != EINTR { return nil }
            guard DispatchTime.now().uptimeNanoseconds < deadline else {
                terminate(pid)
                return nil
            }
            if waited == 0 { usleep(1_000) }
        }
    }

    private static func terminate(_ pid: pid_t) {
        kill(pid, SIGKILL)
        while waitpid(pid, nil, 0) < 0, errno == EINTR {}
    }

    private static func drain(_ descriptor: Int32, deadline: UInt64, maxBytes: Int) -> Data? {
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 1 << 16)
        while true {
            let now = DispatchTime.now().uptimeNanoseconds
            guard now < deadline else { return nil }
            var poller = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
            let remaining = min(deadline - now, 3_600_000_000_000)
            let waitMs = Int32((remaining + 999_999) / 1_000_000)
            let ready = poll(&poller, 1, waitMs)
            if ready < 0, errno == EINTR { continue }
            guard ready > 0 else { return nil }
            let count = read(descriptor, &buffer, buffer.count)
            if count < 0, errno == EINTR { continue }
            guard count > 0 else { return count == 0 ? data : nil }
            guard count <= maxBytes - data.count else { return nil }
            data.append(contentsOf: buffer[0..<count])
        }
    }
}
