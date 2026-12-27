import Foundation

/// One line sent to a tool. If `isReply` is set, wait for a matching line of output before sending the next.
public struct Exchange: Sendable {
    var line: String
    var isReply: (@Sendable (Data) -> Bool)?
}

public struct Command: Sendable {
    var candidates: [String]
    var arguments: [String]
    var extraEnvironment: [String: String] = [:]
    var exchanges: [Exchange] = []
    var timeout: Duration = .seconds(30)
    var maxBytes = 1 << 20
}

public enum RunResult: Sendable {
    case notFound, timeout, tooLarge
    case exited(Int32, stdout: Data, stderr: Data)
    case replied([Data])
}

/// Stops a signed-out tool from opening a sign-in page during a background check, and keeps every tool out of
/// personal folders. Without that, macOS asks the owner to let this app into Documents, which it never needs.
private let checkProfile = """
(version 1)(allow default)(deny lsopen)(deny process-exec (literal "/usr/bin/open") (literal "/usr/bin/osascript"))
(deny file-read* file-write*
  (subpath (string-append (param "HOME") "/Documents")) (subpath (string-append (param "HOME") "/Desktop"))
  (subpath (string-append (param "HOME") "/Downloads")) (subpath (string-append (param "HOME") "/Pictures"))
  (subpath (string-append (param "HOME") "/Movies")) (subpath (string-append (param "HOME") "/Music"))
  (subpath (string-append (param "HOME") "/Library/Mobile Documents")) (subpath "/Volumes"))
"""

public func run(_ c: Command) async -> RunResult {
    await withCheckedContinuation { done in
        DispatchQueue.global().async { done.resume(returning: runBlocking(c)) }
    }
}

private func childEnvironment(_ extra: [String: String]) -> [String: String] {
    let home = NSHomeDirectory()
    var env = [
        "HOME": home, "USER": NSUserName(), "LOGNAME": NSUserName(), "TMPDIR": NSTemporaryDirectory(),
        "SHELL": "/bin/zsh", "TERM": "dumb", "BROWSER": "/usr/bin/false", "NO_BROWSER": "true",
        "PATH": toolPath,
    ]
    env.merge(extra) { _, new in new }
    return env
}

private func runBlocking(_ c: Command) -> RunResult {
    guard let tool = c.candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else { return .notFound }

    let folder = FileManager.default.temporaryDirectory.appending(path: "usage-widget-\(UUID().uuidString)")
    do {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
    } catch { return .exited(-1, stdout: Data(), stderr: Data()) }
    defer { try? FileManager.default.removeItem(at: folder) }

    guard let child = Child(path: "/usr/bin/sandbox-exec",
                            arguments: ["-D", "HOME=" + NSHomeDirectory(), "-p", checkProfile, tool] + c.arguments,
                            environment: childEnvironment(c.extraEnvironment), folder: folder.path)
    else { return .exited(-1, stdout: Data(), stderr: Data()) }
    return child.converse(c)
}

private final class Child {
    private let pid: pid_t
    private var input: Int32, output: Int32, errors: Int32

    /// Starts the process in its own process group, so its children can be ended with it.
    init?(path: String, arguments: [String], environment: [String: String], folder: String) {
        var fds: [Int32] = []
        for _ in 0..<3 {
            var pair: [Int32] = [0, 0]
            guard pipe(&pair) == 0 else { fds.forEach { close($0) }; return nil }
            fds += pair
        }
        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_adddup2(&actions, fds[0], 0)
        posix_spawn_file_actions_adddup2(&actions, fds[3], 1)
        posix_spawn_file_actions_adddup2(&actions, fds[5], 2)
        posix_spawn_file_actions_addchdir_np(&actions, folder)

        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT))
        posix_spawnattr_setpgroup(&attributes, 0)

        let argv = ([path] + arguments).map { strdup($0) } + [nil]
        let envp = environment.map { strdup("\($0)=\($1)") } + [nil]
        defer { (argv + envp).forEach { free($0) } }

        var started: pid_t = 0
        let status = posix_spawn(&started, path, &actions, &attributes, argv, envp)
        [fds[0], fds[3], fds[5]].forEach { close($0) }
        guard status == 0 else { [fds[1], fds[2], fds[4]].forEach { close($0) }; return nil }

        pid = started
        (input, output, errors) = (fds[1], fds[2], fds[4])
        _ = fcntl(input, F_SETNOSIGPIPE, 1)
        for fd in [input, output, errors] { _ = fcntl(fd, F_SETFL, O_NONBLOCK) }
    }

    deinit {
        closeInput()
        close(output)
        close(errors)
    }

    func converse(_ c: Command) -> RunResult {
        let deadline = ContinuousClock.now + c.timeout
        var out = Data(), err = Data(), replies: [Data] = []
        var scanned = 0
        var pending = c.exchanges[...]

        /// Sends lines up to and including the next one that needs a reply.
        func sendNext() {
            while let next = pending.first {
                write(next.line + "\n")
                if next.isReply != nil { return }
                pending.removeFirst()
            }
        }
        sendNext()
        if c.exchanges.isEmpty { closeInput() }

        while true {
            let exited = hasExited()
            read(output, into: &out, limit: c.maxBytes)
            read(errors, into: &err, limit: c.maxBytes)

            while let isReply = pending.first?.isReply, let end = out[scanned...].firstIndex(of: 10) {
                let line = Data(out[scanned..<end])
                scanned = end + 1
                guard isReply(line) else { continue }
                replies.append(line)
                pending.removeFirst()
                sendNext()
            }
            if !c.exchanges.isEmpty, pending.isEmpty {
                closeInput()
                waitForExit(seconds: 2)  // Let it finish by itself: it may be saving its own login.
                end()
                return .replied(replies)
            }
            if out.count + err.count > c.maxBytes { end(); return .tooLarge }
            if exited { return .exited(end(), stdout: out, stderr: err) }
            if ContinuousClock.now >= deadline { end(); return .timeout }

            var fds = [pollfd(fd: output, events: Int16(POLLIN), revents: 0), pollfd(fd: errors, events: Int16(POLLIN), revents: 0)]
            poll(&fds, 2, 50)
            if fds.allSatisfy({ $0.revents & Int16(POLLIN) == 0 && $0.revents != 0 }) { usleep(20_000) }  // both closed
        }
    }

    private func write(_ text: String) {
        guard input >= 0 else { return }
        var bytes = Array(text.utf8)[...]
        while !bytes.isEmpty {
            let n = bytes.withUnsafeBytes { Darwin.write(input, $0.baseAddress, $0.count) }
            if n <= 0 { return }  // The tool has gone or stopped reading; the main loop reports it.
            bytes = bytes.dropFirst(n)
        }
    }

    private func read(_ fd: Int32, into data: inout Data, limit: Int) {
        var buffer = [UInt8](repeating: 0, count: 65_536)
        while data.count <= limit {
            let n = Darwin.read(fd, &buffer, buffer.count)
            if n <= 0 { return }
            data.append(contentsOf: buffer[..<n])
        }
    }

    private func closeInput() {
        if input >= 0 { close(input); input = -1 }
    }

    /// True once the process has exited. Leaves it unreaped, so its group id can't be reused yet.
    private func hasExited() -> Bool {
        var info = siginfo_t()
        return waitid(P_PID, id_t(pid), &info, WEXITED | WNOHANG | WNOWAIT) == 0 && info.si_pid == pid
    }

    private func waitForExit(seconds: Double) {
        let deadline = ContinuousClock.now + .seconds(seconds)
        while !hasExited(), ContinuousClock.now < deadline { usleep(20_000) }
    }

    /// Ends the whole process group, politely first, and returns the exit code.
    @discardableResult private func end() -> Int32 {
        killpg(pid, SIGTERM)
        waitForExit(seconds: 2)
        killpg(pid, SIGKILL)
        var status: Int32 = 0
        while waitpid(pid, &status, 0) == -1, errno == EINTR {}
        return status & 0x7f == 0 ? (status >> 8) & 0xff : -1
    }
}
