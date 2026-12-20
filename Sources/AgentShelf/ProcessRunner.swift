import Darwin
import Foundation

struct RunResult: Sendable {
    let status: Int32
    let output: String
    let timedOut: Bool
}

enum ProcessRunner {
    /// Pass arguments verbatim. Only the caller decides whether to invoke a shell.
    static func run(executable: String, arguments: [String], timeout: TimeInterval,
                    maxOutputBytes: Int = 65_536) async -> RunResult {
        let cancellation = DispatchSemaphore(value: 0)
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .utility).async {
                    let result = execute(executable, arguments, timeout, maxOutputBytes, cancellation)
                    continuation.resume(returning: result)
                }
            }
        } onCancel: {
            cancellation.signal()
        }
    }

    private static func execute(_ path: String, _ args: [String], _ timeout: TimeInterval,
                                _ maxOutputBytes: Int, _ cancellation: DispatchSemaphore) -> RunResult {
        func failure(_ code: Int32) -> RunResult {
            RunResult(status: 127, output: String(cString: strerror(code)), timedOut: false)
        }
        guard cancellation.wait(timeout: .now()) != .success else {
            return RunResult(status: 130, output: "", timedOut: false)
        }
        guard timeout > 0, timeout.isFinite else {
            return RunResult(status: 124, output: "", timedOut: true)
        }
        guard path.hasPrefix("/"), !path.utf8.contains(0), !args.contains(where: { $0.utf8.contains(0) })
        else { return failure(EINVAL) }

        var pipeFD: [Int32] = [-1, -1]
        guard pipe(&pipeFD) == 0 else { return failure(errno) }
        let input = pipeFD[0]
        defer { close(input) }
        guard fcntl(input, F_SETFL, O_NONBLOCK) == 0 else {
            let code = errno
            close(pipeFD[1])
            return failure(code)
        }
        let deadline = DispatchTime.now() + timeout
        var pid: pid_t = 0
        let code = launch(path, args, pipeFD[1], &pid)
        close(pipeFD[1])
        guard code == 0 else { return failure(code) }

        var bytes = Data()
        var truncated = false
        var buffer = [UInt8](repeating: 0, count: 16_384)
        var descriptor = pollfd(fd: input, events: Int16(POLLIN), revents: 0)
        // Keep draining after the capture limit to prevent a full pipe blocking the child.
        // A finite batch also lets a noisy process be cancelled and time out.
        func drain() {
            for _ in 0..<16 {
                let count = read(input, &buffer, buffer.count)
                if count == 0 { descriptor.fd = -1 }
                guard count > 0 else { return }
                let limit = min(max(maxOutputBytes, 0), 4 * 1_048_576)
                let take = min(count, max(limit - bytes.count, 0))
                bytes.append(contentsOf: buffer.prefix(take))
                if take < count { truncated = true }
            }
        }
        func result(_ status: Int32, timedOut: Bool = false) -> RunResult {
            // A grandchild may still hold the write end. Never wait for EOF after exit.
            drain()
            let output = String(decoding: bytes, as: UTF8.self) + (truncated ? "\n…（输出已截断）" : "")
            return RunResult(status: status, output: output, timedOut: timedOut)
        }

        var status: Int32 = 0
        while true {
            let child = waitpid(pid, &status, WNOHANG)
            if child == pid {
                let signal = status & 0x7f
                return result(signal == 0 ? (status >> 8) & 0xff : 128 + signal)
            }
            if child < 0 {
                if errno == EINTR { continue }
                return failure(errno)
            }
            let cancelled = cancellation.wait(timeout: .now()) == .success
            if cancelled || DispatchTime.now() >= deadline {
                // The process group is private to this launch. Keep its leader unreaped
                // until the final signal so its PID cannot be reused between signals.
                kill(-pid, SIGTERM)
                usleep(100_000)
                kill(-pid, SIGKILL)
                while waitpid(pid, &status, 0) < 0 && errno == EINTR {}
                return result(cancelled ? 130 : 124, timedOut: !cancelled)
            }
            if poll(&descriptor, 1, 25) > 0 { drain() }
        }
    }

    private static func launch(_ path: String, _ args: [String], _ output: Int32,
                               _ pid: inout pid_t) -> Int32 {
        var actions: posix_spawn_file_actions_t?
        var attributes: posix_spawnattr_t?
        var code = posix_spawn_file_actions_init(&actions)
        guard code == 0 else { return code }
        defer { posix_spawn_file_actions_destroy(&actions) }
        code = posix_spawnattr_init(&attributes)
        guard code == 0 else { return code }
        defer { posix_spawnattr_destroy(&attributes) }

        var emptyMask: sigset_t = 0
        let flags = POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGMASK
        let setup = [
            posix_spawnattr_setflags(&attributes, Int16(flags)),
            posix_spawnattr_setpgroup(&attributes, 0),
            posix_spawnattr_setsigmask(&attributes, &emptyMask),
            posix_spawn_file_actions_adddup2(&actions, output, STDOUT_FILENO),
            posix_spawn_file_actions_adddup2(&actions, output, STDERR_FILENO),
            posix_spawn_file_actions_addopen(&actions, STDIN_FILENO, "/dev/null", O_RDONLY, 0)
        ]
        if let error = setup.first(where: { $0 != 0 }) { return error }

        var argv = ([path] + args).map { strdup($0) }
        defer { argv.forEach { free($0) } }
        guard !argv.contains(where: { $0 == nil }) else { return ENOMEM }
        argv.append(nil)
        return posix_spawn(&pid, path, &actions, &attributes, &argv, environ)
    }
}
