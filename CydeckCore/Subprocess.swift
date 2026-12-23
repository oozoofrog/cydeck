import Darwin
import Foundation

/// Runs a program with an argv array (no shell) and a timeout, in its own process group so a timeout
/// or cancellation also ends anything it started: SIGTERM to the group, then SIGKILL to whatever is
/// left of the group after a 1 s grace, whether or not the pipes are still open. (A descendant that
/// leaves the group with setsid/setpgid is out of reach.) Output is capped so a chatty child can't grow
/// memory without bound. Reads never block past the deadline: a grandchild that keeps the pipes open
/// after the child exited only delays the return by `pipeGrace`. Cancelling the task that calls `run`
/// ends the group the same way, and `run` returns promptly with `cancelled = true`.
public enum Subprocess {
    public struct Result: Sendable {
        public var status: Int32
        public var stdout: String
        public var stderr: String
        public var timedOut: Bool
        public var cancelled = false
        public var succeeded: Bool { status == 0 && !timedOut && !cancelled }
    }

    public struct LaunchError: Error, CustomStringConvertible {
        public let description: String
    }

    static let outputCap = 256 * 1024
    static let pipeGrace: TimeInterval = 2

    /// Test hook (SIM-032): receives the executable of each launch that the current task attempts.
    @TaskLocal static var launchObserver: (@Sendable (String) -> Void)?

    public static func run(_ executable: String, _ arguments: [String], environment: [String: String]? = nil,
                           timeout: TimeInterval, currentDirectory: URL? = nil) async throws -> Result {
        launchObserver?(executable)
        let child = try spawn(executable, arguments, environment: environment, currentDirectory: currentDirectory)
        let deadline = Proc.nowNs() + UInt64(max(0, timeout) * 1e9)
        let (wakes, wake) = AsyncStream<Wake>.makeStream()
        // A task of its own: it still has to end and reap the child after the caller is cancelled.
        let supervisor = Task { await supervise(child, deadline: deadline, wakes: wakes, wake: wake) }
        return await withTaskCancellationHandler { await supervisor.value } onCancel: { wake.yield(.cancel) }
    }

    private struct Child: Sendable { var pid: pid_t; var out: Int32; var err: Int32 }
    private enum Wake: Sendable { case check, cancel }

    private static func spawn(_ executable: String, _ arguments: [String], environment: [String: String]?,
                              currentDirectory: URL?) throws -> Child {
        var outFDs: [Int32] = [-1, -1], errFDs: [Int32] = [-1, -1]
        guard pipe(&outFDs) == 0 else { throw LaunchError(description: "pipe failed: \(String(cString: strerror(errno)))") }
        guard pipe(&errFDs) == 0 else {
            close(outFDs[0]); close(outFDs[1])
            throw LaunchError(description: "pipe failed: \(String(cString: strerror(errno)))")
        }
        for fd in [outFDs[0], errFDs[0]] { _ = fcntl(fd, F_SETFD, FD_CLOEXEC); _ = fcntl(fd, F_SETFL, O_NONBLOCK) }

        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_adddup2(&actions, outFDs[1], 1)
        posix_spawn_file_actions_adddup2(&actions, errFDs[1], 2)
        if let dir = currentDirectory { posix_spawn_file_actions_addchdir_np(&actions, dir.path) }

        var attr: posix_spawnattr_t?
        posix_spawnattr_init(&attr)
        defer { posix_spawnattr_destroy(&attr) }
        // Own process group (pgid = child pid); no inherited descriptors beyond 0–2; default signal
        // dispositions (the caller may ignore SIGINT/SIGPIPE).
        posix_spawnattr_setflags(&attr, Int16(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK))
        posix_spawnattr_setpgroup(&attr, 0)
        var all = sigset_t(); sigfillset(&all)
        posix_spawnattr_setsigdefault(&attr, &all)
        var none = sigset_t(); sigemptyset(&none)
        posix_spawnattr_setsigmask(&attr, &none)

        let argv: [UnsafeMutablePointer<CChar>?] = ([executable] + arguments).map { strdup($0) } + [nil]
        defer { argv.forEach { free($0) } }
        let envStrings = (environment ?? ProcessInfo.processInfo.environment).map { "\($0.key)=\($0.value)" }
        let envp: [UnsafeMutablePointer<CChar>?] = envStrings.map { strdup($0) } + [nil]
        defer { envp.forEach { free($0) } }

        var pid: pid_t = 0
        let rc = posix_spawn(&pid, executable, &actions, &attr, argv, envp)
        close(outFDs[1]); close(errFDs[1])
        guard rc == 0 else {
            close(outFDs[0]); close(errFDs[0])
            throw LaunchError(description: "could not start \((executable as NSString).lastPathComponent): \(String(cString: strerror(rc)))")
        }

        return Child(pid: pid, out: outFDs[0], err: errFDs[0])
    }

    private static func supervise(_ child: Child, deadline: UInt64, wakes: AsyncStream<Wake>,
                                  wake: AsyncStream<Wake>.Continuation) async -> Result {
        let pid = child.pid
        var out = Data(), err = Data()
        var open: [Int32: Bool] = [child.out: true, child.err: false] // fd -> isStdout
        var status: Int32?
        var timedOut = false, cancelled = false
        var graceEnd: UInt64?
        var killStage = 0 // 0 none, 1 TERM sent, 2 KILL sent
        var killAt: UInt64 = 0
        var buffer = [UInt8](repeating: 0, count: 16 * 1024)

        func reap() {
            guard status == nil else { return }
            var st: Int32 = 0
            let r = waitpid(pid, &st, WNOHANG)
            if r == pid {
                if (st & 0x7f) == 0 { status = (st >> 8) & 0xff } else { status = 128 + (st & 0x7f) }
            } else if r < 0 && errno == ECHILD {
                status = -1
            }
        }

        func terminateGroup() {
            let now = Proc.nowNs()
            if killStage == 0 {
                killpg(pid, SIGTERM); kill(pid, SIGTERM)
                killStage = 1; killAt = now + 1_000_000_000
            } else if killStage == 1, now >= killAt {
                killpg(pid, SIGKILL); kill(pid, SIGKILL)
                killStage = 2
            }
        }

        /// Reads what the pipes hold. Stops after a while, so that a chatty child can't hold up the deadline.
        func readPipes() {
            for (fd, isOut) in open {
                var reads = 0
                while true {
                    let n = read(fd, &buffer, buffer.count)
                    if n > 0 {
                        let chunk = buffer.prefix(n)
                        if isOut { if out.count < outputCap { out.append(contentsOf: chunk.prefix(outputCap - out.count)) } }
                        else if err.count < outputCap { err.append(contentsOf: chunk.prefix(outputCap - err.count)) }
                        reads += 1
                        if reads == 64 { wake.yield(.check); break }
                        continue
                    }
                    if n == 0 || (errno != EAGAIN && errno != EINTR) { open[fd] = nil; close(fd) }
                    break
                }
            }
        }

        // The kernel reports output and the exit at once; the ticks cover the deadlines and anything it misses.
        let events = KernelEvents { _ in wake.yield(.check) }
        events?.add(EVFILT_READ, UInt(child.out))
        events?.add(EVFILT_READ, UInt(child.err))
        events?.add(EVFILT_PROC, UInt(pid), flags: UInt32(NOTE_EXIT))
        let ticks = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(50))
                wake.yield(.check)
            }
        }
        defer { ticks.cancel() }
        var next = wakes.makeAsyncIterator()

        while true {
            reap()
            readPipes()
            let now = Proc.nowNs()
            if cancelled || timedOut {
                if status == nil || !open.isEmpty { terminateGroup() }
            } else if status == nil, now >= deadline {
                timedOut = true
                terminateGroup()
            }
            if status != nil {
                if open.isEmpty { break }
                if graceEnd == nil { graceEnd = now + UInt64(pipeGrace * 1e9) }
                // Child gone but something still holds the pipes: stop reading after the grace period.
                if now >= graceEnd! || killStage == 2 { break }
            }
            if await next.next() == .cancel { cancelled = true }
        }
        for fd in open.keys { close(fd) }
        // A cancellation that arrived together with the exit still counts, and still ends the rest of the group.
        wake.finish()
        while !cancelled, let event = await next.next() { cancelled = event == .cancel }
        if cancelled, killStage == 0 {
            killpg(pid, SIGTERM)
            killStage = 1; killAt = Proc.nowNs() + 1_000_000_000
        }
        if killStage > 0 {
            // Timed out or cancelled: the leader may be gone (and the pipes closed) while something it
            // started ignores SIGTERM. Give the group the rest of its grace period, then SIGKILL it.
            while killpg(pid, 0) == 0, Proc.nowNs() < killAt { try? await Task.sleep(for: .milliseconds(20)) }
            if killpg(pid, 0) == 0 { killpg(pid, SIGKILL) }
        }
        return Result(status: status ?? -1, stdout: String(decoding: out, as: UTF8.self),
                      stderr: String(decoding: err, as: UTF8.self), timedOut: timedOut, cancelled: cancelled)
    }
}
