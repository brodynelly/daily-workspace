import Darwin
import Foundation

/// Spawn plumbing for `QuickPanelCommandRunner`: pipes, descriptors, the child's environment and its stdin.
extension QuickPanelCommandRunner {
    static func configurePipe(_ descriptors: [Int32]) throws {
        for fd in descriptors {
            guard fcntl(fd, F_SETFD, FD_CLOEXEC) == 0 else { throw QuickPanelCommandError.ioFailed }
        }
        let flags = fcntl(descriptors[0], F_GETFL)
        guard flags >= 0, fcntl(descriptors[0], F_SETFL, flags | O_NONBLOCK) == 0 else {
            throw QuickPanelCommandError.ioFailed
        }
    }

    /// A minimal environment plus the caller's, with Homebrew ahead of the caller's PATH.
    static func childEnvironment(_ environment: [String: String]) -> [String: String] {
        var childEnvironment: [String: String] = [
            "HOME": FileManager.default.homeDirectoryForCurrentUser.path,
            "TMPDIR": FileManager.default.temporaryDirectory.path,
            "USER": NSUserName(),
            "LANG": "en_US.UTF-8",
        ]
        childEnvironment.merge(environment) { _, replacement in replacement }
        childEnvironment["PATH"] =
            "/opt/homebrew/bin:/usr/local/bin:"
            + (environment["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin")
        return childEnvironment
    }

    static func configureSpawn(
        actions: inout posix_spawn_file_actions_t?, attributes: inout posix_spawnattr_t?, stdin: StandardInputPipe,
        stdoutPipe: [Int32], stderrPipe: [Int32]
    ) throws {
        // The runner spawns from a Dispatch worker thread, which blocks asynchronous signals, and posix_spawn
        // keeps the caller's signal mask and ignored signals. A child that waits for SIGCHLD (the Luuna client
        // relaunches itself) would never see its own child exit, so start every child with nothing blocked and
        // default actions. CLOEXEC_DEFAULT passes only the three descriptors set up below, so no app socket or
        // another helper's pipe reaches the child. stdin is /dev/null unless the caller hands the child input.
        var noSignals = sigset_t()
        var allSignals = sigset_t()
        sigemptyset(&noSignals)
        sigfillset(&allSignals)
        let flags = POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_CLOEXEC_DEFAULT
        guard posix_spawnattr_setflags(&attributes, Int16(flags)) == 0,
            posix_spawnattr_setpgroup(&attributes, 0) == 0,
            posix_spawnattr_setsigmask(&attributes, &noSignals) == 0,
            posix_spawnattr_setsigdefault(&attributes, &allSignals) == 0,
            stdin.addSpawnActions(&actions),
            posix_spawn_file_actions_adddup2(&actions, stdoutPipe[1], STDOUT_FILENO) == 0,
            posix_spawn_file_actions_adddup2(&actions, stderrPipe[1], STDERR_FILENO) == 0,
            posix_spawn_file_actions_addclose(&actions, stdoutPipe[0]) == 0,
            posix_spawn_file_actions_addclose(&actions, stderrPipe[0]) == 0,
            posix_spawn_file_actions_addclose(&actions, stdoutPipe[1]) == 0,
            posix_spawn_file_actions_addclose(&actions, stderrPipe[1]) == 0
        else { throw QuickPanelCommandError.ioFailed }
    }
}

/// The child's stdin: /dev/null, or a pipe the runner fills once right after spawn and then closes. Its
/// descriptors close when it goes away, on every path.
final class StandardInputPipe {
    private let data: Data?
    private var descriptors: [Int32] = [-1, -1]

    init(_ data: Data?) throws {
        self.data = data
        guard data != nil else { return }
        guard pipe(&descriptors) == 0 else { throw QuickPanelCommandError.ioFailed }
        // A child that exits without reading must not raise SIGPIPE in the app.
        guard descriptors.allSatisfy({ fcntl($0, F_SETFD, FD_CLOEXEC) == 0 }),
            fcntl(descriptors[1], F_SETNOSIGPIPE, 1) == 0
        else {
            closeAll()
            throw QuickPanelCommandError.ioFailed
        }
    }

    deinit { closeAll() }

    /// stdin from the pipe's read end, or /dev/null.
    func addSpawnActions(_ actions: inout posix_spawn_file_actions_t?) -> Bool {
        guard data != nil else {
            return posix_spawn_file_actions_addopen(&actions, STDIN_FILENO, "/dev/null", O_RDONLY, 0) == 0
        }
        return posix_spawn_file_actions_adddup2(&actions, descriptors[0], STDIN_FILENO) == 0
            && posix_spawn_file_actions_addclose(&actions, descriptors[0]) == 0
            && posix_spawn_file_actions_addclose(&actions, descriptors[1]) == 0
    }

    /// After spawn: writes the input and closes the pipe, so the child sees end of file. The input fits in the
    /// pipe's buffer (`QuickPanelCommandRunner.standardInputLimit`), so this never waits on the child. A child that
    /// already exited (EPIPE) is reported by its exit status, not here.
    func feed() {
        guard let data else { return }
        _ = close(descriptors[0])
        descriptors[0] = -1
        let fd = descriptors[1]
        data.withUnsafeBytes { bytes in
            guard let base = bytes.baseAddress else { return }
            var offset = 0
            while offset < bytes.count {
                let written = write(fd, base + offset, bytes.count - offset)
                if written > 0 {
                    offset += written
                } else if written < 0 && errno == EINTR {
                    continue
                } else {
                    return
                }
            }
        }
        closeAll()
    }

    private func closeAll() {
        for fd in descriptors where fd >= 0 { _ = close(fd) }
        descriptors = [-1, -1]
    }
}
