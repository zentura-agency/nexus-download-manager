import Darwin
import Foundation
import NexusCore

/// How a running child process is stopped (pause, cancel, timeout).
public struct ChildTerminationPolicy: Sendable, Hashable {
    /// Wait after SIGINT before sending SIGTERM.
    public var interruptGrace: TimeInterval
    /// Wait after SIGTERM before sending SIGKILL.
    public var terminateGrace: TimeInterval

    public init(interruptGrace: TimeInterval, terminateGrace: TimeInterval) {
        self.interruptGrace = interruptGrace
        self.terminateGrace = terminateGrace
    }

    /// SIGINT, 3 s, SIGTERM, 2 s, SIGKILL.
    public static let standard = ChildTerminationPolicy(interruptGrace: 3, terminateGrace: 2)
}

/// What to run and how to collect its output.
public struct ChildProcessConfiguration: Sendable {
    public enum StdoutMode: Sendable, Hashable {
        /// Deliver stdout line by line to the callback (nothing is kept).
        case lines
        /// Keep stdout (for `-J`); the child is killed when it writes more than `maxBytes`.
        case capture(maxBytes: Int)
    }

    /// Absolute path of the program (never looked up in PATH, never run through a shell).
    public var executable: URL
    public var arguments: [String]
    /// The complete environment. Nothing is inherited from Nexus.
    public var environment: [String: String]
    public var workingDirectory: URL
    /// Stop the child (with the termination policy) after this many seconds.
    public var timeout: TimeInterval?
    public var stdout: StdoutMode
    /// Longest line delivered; longer lines are dropped.
    public var maxLineBytes: Int
    /// How much of stderr is kept for error classification (newest lines win).
    public var stderrRingBytes: Int
    public var termination: ChildTerminationPolicy

    public init(executable: URL, arguments: [String], environment: [String: String], workingDirectory: URL,
                timeout: TimeInterval? = nil, stdout: StdoutMode = .lines, maxLineBytes: Int = 64 << 10,
                stderrRingBytes: Int = 256 << 10, termination: ChildTerminationPolicy = .standard) {
        self.executable = executable
        self.arguments = arguments
        self.environment = environment
        self.workingDirectory = workingDirectory
        self.timeout = timeout
        self.stdout = stdout
        self.maxLineBytes = maxLineBytes
        self.stderrRingBytes = stderrRingBytes
        self.termination = termination
    }
}

/// How a child process ended.
public struct ChildProcessResult: Sendable, Hashable {
    /// Exit status, nil when the child was killed by a signal.
    public var exitCode: Int32?
    /// Terminating signal, nil after a normal exit.
    public var signal: Int32?
    /// stdout in capture mode (empty in line mode).
    public var stdout: Data
    /// Capture mode: stdout exceeded its limit and the child was killed.
    public var stdoutOverflow: Bool
    /// The newest stderr lines (bounded by `stderrRingBytes`).
    public var stderrLines: [String]
    /// The timeout fired and the child was stopped.
    public var timedOut: Bool

    public var stderrText: String { stderrLines.joined(separator: "\n") }
}

/// Runs a program as a hardened child process.
///
/// - `posix_spawn` with an argv array (no shell), an explicit environment, and the working
///   directory set by the spawn itself.
/// - The child leads its own process group (`POSIX_SPAWN_SETPGROUP`), so signals reach every
///   process it starts (ffmpeg, Deno); anything left in the group when it exits is killed.
/// - `POSIX_SPAWN_CLOEXEC_DEFAULT`: only fds 0-2 are inherited (stdin is `/dev/null`, stdout and
///   stderr are pipes); signal dispositions and the mask are reset to defaults.
/// - Output is read by one thread per pipe (`poll` + `read`), split into lines capped at
///   `maxLineBytes`. Everything the child wrote is read, however busy the Mac is, and every line
///   reaches its callback before `run` returns.
/// - A process outside the group that keeps a pipe open (it called `setsid`) makes `run` wait at
///   most 10 s after the child exits, 5 s once it is quiet; a cancel or the timeout ends the wait
///   sooner. The child's own output is read in full either way.
/// - Cancelling the calling task, or the timeout, sends SIGINT to the group, then SIGTERM, then
///   SIGKILL (``ChildTerminationPolicy``). `run` returns only after the child is gone, then throws
///   `CancellationError` if the task was cancelled.
public enum ChildProcess {
    public static func run(
        _ configuration: ChildProcessConfiguration,
        onStdoutLine: (@Sendable (String) -> Void)? = nil,
        onStderrLine: (@Sendable (String) -> Void)? = nil
    ) async throws -> ChildProcessResult {
        try Task.checkCancellation()
        let run = try ChildRun.spawn(configuration, onStdoutLine: onStdoutLine, onStderrLine: onStderrLine)
        let result = await withTaskCancellationHandler {
            await run.result()
        } onCancel: {
            run.requestStop()
        }
        if Task.isCancelled { throw CancellationError() }
        return result
    }
}

// MARK: - Implementation

/// Splits a byte stream into lines, dropping lines longer than the cap.
struct LineSplitter {
    let maxLineBytes: Int
    private var buffer: [UInt8] = []
    private var discarding = false

    init(maxLineBytes: Int) {
        self.maxLineBytes = max(1, maxLineBytes)
    }

    mutating func feed<C: Collection>(_ bytes: C, emit: (String) -> Void) where C.Element == UInt8 {
        for byte in bytes {
            if byte == UInt8(ascii: "\n") {
                if !discarding { emit(Self.decode(buffer)) }
                buffer.removeAll(keepingCapacity: true)
                discarding = false
            } else if !discarding {
                buffer.append(byte)
                if buffer.count > maxLineBytes {
                    buffer.removeAll(keepingCapacity: false)
                    discarding = true
                }
            }
        }
    }

    mutating func finish(emit: (String) -> Void) {
        if !discarding, !buffer.isEmpty { emit(Self.decode(buffer)) }
        buffer.removeAll()
        discarding = false
    }

    private static func decode(_ bytes: [UInt8]) -> String {
        var line = String(decoding: bytes, as: UTF8.self)
        if line.hasSuffix("\r") { line.removeLast() }
        return line
    }
}

/// Bytes waiting to be read on a pipe, or nil when the descriptor can't tell.
func readableBytes(_ fd: Int32) -> Int? {
    let fionread: UInt = 0x4004_667F   // FIONREAD = _IOR('f', 127, int); Swift doesn't import the macro
    var count: Int32 = 0
    return ioctl(fd, fionread, &count) == 0 ? Int(count) : nil
}

/// Newest lines up to a byte budget.
struct LineRing {
    let maxBytes: Int
    private(set) var lines: [String] = []
    private var bytes = 0

    init(maxBytes: Int) {
        self.maxBytes = max(1, maxBytes)
    }

    mutating func append(_ line: String) {
        lines.append(line)
        bytes += line.utf8.count + 1
        var drop = 0
        while bytes > maxBytes, drop < lines.count {
            bytes -= lines[drop].utf8.count + 1
            drop += 1
        }
        if drop > 0 { lines.removeFirst(drop) }
    }
}

private final class ChildRun: @unchecked Sendable {
    private let lock = NSLock()
    let pid: pid_t
    private let configuration: ChildProcessConfiguration
    private let onStdoutLine: (@Sendable (String) -> Void)?
    private let onStderrLine: (@Sendable (String) -> Void)?

    // Guarded by `lock`.
    private var reaped = false
    private var waitStatus: Int32 = 0
    private var stdoutOpen = true
    private var stderrOpen = true
    private var stdoutData = Data()
    private var overflow = false
    private var stdoutSplitter: LineSplitter
    private var stderrSplitter: LineSplitter
    private var stderrRing: LineRing
    private var timedOut = false
    private var stopRequested = false
    /// A stop (cancel, pause, timeout) came before or after the child was gone: once its own output
    /// is read, the readers stop instead of waiting for an EOF that a straggler holds back.
    private var abandonPipes = false
    private var finished: ChildProcessResult?
    private var continuation: CheckedContinuation<ChildProcessResult, Never>?
    /// When the child was reaped (uptime, ns); `pipeGrace` and `pipeLimit` count from here.
    private var reapedUptime: UInt64?
    private var timer: Task<Void, Never>?

    /// A process that left the group could keep the pipes open forever. Once the child is gone and
    /// its own output is read, the readers keep draining whatever arrives and give up waiting for
    /// EOF after this many seconds without data...
    static let pipeGrace: TimeInterval = 5
    /// ...and this long after the child is gone at the latest, however often a straggler writes.
    static let pipeLimit: TimeInterval = 10

    private init(pid: pid_t, configuration: ChildProcessConfiguration,
                 onStdoutLine: (@Sendable (String) -> Void)?, onStderrLine: (@Sendable (String) -> Void)?) {
        self.pid = pid
        self.configuration = configuration
        self.onStdoutLine = onStdoutLine
        self.onStderrLine = onStderrLine
        stdoutSplitter = LineSplitter(maxLineBytes: configuration.maxLineBytes)
        stderrSplitter = LineSplitter(maxLineBytes: configuration.maxLineBytes)
        stderrRing = LineRing(maxBytes: configuration.stderrRingBytes)
    }

    // MARK: Spawn

    static func spawn(_ config: ChildProcessConfiguration, onStdoutLine: (@Sendable (String) -> Void)?,
                      onStderrLine: (@Sendable (String) -> Void)?) throws -> ChildRun {
        let path = config.executable.path
        guard path.hasPrefix("/") else {
            throw NexusError.siteMedia(.engineMissing, "The site engine path is not absolute.")
        }
        var out: [Int32] = [-1, -1]
        var err: [Int32] = [-1, -1]
        guard pipe(&out) == 0 else { throw posixError("pipe") }
        guard pipe(&err) == 0 else {
            close(out[0]); close(out[1])
            throw posixError("pipe")
        }
        for fd in out + err { _ = fcntl(fd, F_SETFD, FD_CLOEXEC) }

        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_adddup2(&actions, out[1], 1)
        posix_spawn_file_actions_adddup2(&actions, err[1], 2)
        posix_spawn_file_actions_addchdir_np(&actions, config.workingDirectory.path)

        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        let flags = POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK
        posix_spawnattr_setflags(&attributes, Int16(flags))
        posix_spawnattr_setpgroup(&attributes, 0)
        var emptyMask = sigset_t()
        sigemptyset(&emptyMask)
        posix_spawnattr_setsigmask(&attributes, &emptyMask)
        var defaults = sigset_t()
        sigemptyset(&defaults)
        for sig in [SIGINT, SIGTERM, SIGHUP, SIGQUIT, SIGPIPE, SIGCHLD, SIGALRM, SIGUSR1, SIGUSR2, SIGTSTP, SIGTTIN, SIGTTOU] {
            sigaddset(&defaults, sig)
        }
        posix_spawnattr_setsigdefault(&attributes, &defaults)

        let argv = ([path] + config.arguments).map { strdup($0) } + [nil]
        let envp = config.environment.sorted { $0.key < $1.key }.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer {
            for p in argv { free(p) }
            for p in envp { free(p) }
        }
        var pid: pid_t = 0
        let rc = posix_spawn(&pid, path, &actions, &attributes, argv, envp)
        close(out[1])
        close(err[1])
        guard rc == 0 else {
            close(out[0])
            close(err[0])
            let reason = String(cString: strerror(rc))
            throw NexusError.siteMedia(.engineMissing, "The site engine couldn't start (\(reason)).")
        }
        let run = ChildRun(pid: pid, configuration: config, onStdoutLine: onStdoutLine, onStderrLine: onStderrLine)
        run.start(stdoutFD: out[0], stderrFD: err[0])
        return run
    }

    private static func posixError(_ call: String) -> NexusError {
        .fileSystem("\(call) failed: \(String(cString: strerror(errno)))")
    }

    private func start(stdoutFD: Int32, stderrFD: Int32) {
        startReader(fd: stdoutFD, isStdout: true)
        startReader(fd: stderrFD, isStdout: false)

        let pid = self.pid
        let reaper = Thread { [self] in
            var info = siginfo_t()
            // Wait for exit without reaping, so the pid (= process group id) cannot be reused
            // while stragglers in the group are killed.
            while waitid(P_PID, id_t(pid), &info, WEXITED | WNOWAIT) == -1, errno == EINTR {}
            // One kill can miss a process that is being forked at that moment, so repeat until no
            // live member is left: the kill then fails (EPERM while only the unreaped child is left,
            // ESRCH when nobody is). Usually that is the first or second try; at most about 0.2 s.
            var sweeps = 0
            while kill(-pid, SIGKILL) == 0, sweeps < 100 {
                sweeps += 1
                usleep(2_000)
            }
            lock.lock()
            var status: Int32 = 0
            while waitpid(pid, &status, 0) == -1, errno == EINTR {}
            reaped = true
            reapedUptime = DispatchTime.now().uptimeNanoseconds
            waitStatus = status
            if stopRequested { abandonPipes = true }
            lock.unlock()
            finishIfDone()
        }
        reaper.name = "nexus.child-reaper"
        reaper.start()

        if let timeout = configuration.timeout, timeout > 0 {
            let task = Task.detached { [self] in
                try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                if Task.isCancelled { return }
                stop(timedOut: true)
            }
            lock.lock()
            timer = task
            lock.unlock()
        }
    }

    /// What one reader knows about its pipe.
    private struct PipeDrain {
        /// When data last arrived (uptime, ns).
        var lastData = DispatchTime.now().uptimeNanoseconds
        /// How much in the pipe may still be the child's own output: nil until the reader has seen
        /// that the child is gone, 0 once all of it is read.
        var childBytesLeft: Int?

        mutating func didRead(_ count: Int) {
            lastData = DispatchTime.now().uptimeNanoseconds
            if let left = childBytesLeft { childBytesLeft = max(0, left - count) }
        }
    }

    /// Reads one pipe until EOF on its own thread. Everything the child wrote is read, even when it
    /// has exited and the callbacks are slow. Only an EOF that never comes (a straggler keeps the
    /// pipe open) ends the loop early, once the child's own output is read (`shouldStopReading`).
    private func startReader(fd: Int32, isStdout: Bool) {
        let reader = Thread { [self] in
            _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
            var buffer = [UInt8](repeating: 0, count: 64 << 10)
            var drain = PipeDrain()
            reading: while true {
                var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
                let ready = poll(&pfd, 1, 250)
                if ready < 0 {
                    if errno == EINTR { continue }
                    break reading
                }
                if ready == 0 {
                    if shouldStopReading(fd, &drain, pipeEmpty: true) { break reading }
                    continue
                }
                // Readable: data, EOF or an error. Drain everything that is there now.
                while true {
                    let n = buffer.withUnsafeMutableBytes { read(fd, $0.baseAddress, $0.count) }
                    if n > 0 {
                        drain.didRead(n)
                        buffer.withUnsafeBufferPointer { consume(UnsafeBufferPointer(rebasing: $0[0..<n]), isStdout: isStdout) }
                        // A writer that never pauses keeps this loop from ever going back to poll().
                        if shouldStopReading(fd, &drain, pipeEmpty: false) { break reading }
                        continue
                    }
                    if n == 0 { break reading }                            // EOF
                    if errno == EINTR { continue }
                    if errno == EAGAIN || errno == EWOULDBLOCK {           // drained for now
                        if shouldStopReading(fd, &drain, pipeEmpty: true) { break reading }
                        break
                    }
                    break reading                                          // read error
                }
            }
            close(fd)
            streamEnded(isStdout: isStdout)
        }
        reader.name = isStdout ? "nexus.child.stdout" : "nexus.child.stderr"
        reader.start()
    }

    /// Whether a reader stops before EOF: never while the child runs or any of its own output is
    /// unread. Once the child is gone, everything it wrote is in the pipe (or already read), ahead
    /// of whatever a straggler writes later. So the reader notes how many bytes are there and reads
    /// at least that many, or until it finds the pipe empty. After that it stops at once after a
    /// stop request, `pipeLimit` after the child is gone, or after `pipeGrace` without data.
    private func shouldStopReading(_ fd: Int32, _ drain: inout PipeDrain, pipeEmpty: Bool) -> Bool {
        let (reapedAt, abandon) = lock.withLock { (reapedUptime, abandonPipes) }
        guard let reapedAt else { return false }
        if drain.childBytesLeft == nil {
            // First look since the reap; an empty pipe seen before it proves nothing. If the count
            // is unknown, the reader waits until it finds the pipe empty.
            drain.childBytesLeft = readableBytes(fd) ?? .max
        } else if pipeEmpty {
            drain.childBytesLeft = 0
        }
        guard drain.childBytesLeft == 0 else { return false }
        if abandon { return true }
        let now = DispatchTime.now().uptimeNanoseconds
        return now >= reapedAt + Self.nanoseconds(Self.pipeLimit)
            || now >= max(reapedAt, drain.lastData) + Self.nanoseconds(Self.pipeGrace)
    }

    private static func nanoseconds(_ seconds: TimeInterval) -> UInt64 {
        UInt64(seconds * 1_000_000_000)
    }

    // MARK: Output

    private func consume(_ bytes: UnsafeBufferPointer<UInt8>, isStdout: Bool) {
        var lines: [String] = []
        var killNow = false
        lock.lock()
        if isStdout {
            switch configuration.stdout {
            case .capture(let maxBytes):
                if !overflow {
                    if stdoutData.count + bytes.count > maxBytes {
                        overflow = true
                        killNow = !reaped
                    } else {
                        stdoutData.append(bytes)
                    }
                }
            case .lines:
                stdoutSplitter.feed(bytes) { lines.append($0) }
            }
        } else {
            stderrSplitter.feed(bytes) { lines.append($0) }
            for line in lines { stderrRing.append(line) }
        }
        if killNow { kill(-pid, SIGKILL) }
        lock.unlock()
        deliver(lines, isStdout: isStdout)
    }

    private func streamEnded(isStdout: Bool) {
        var lines: [String] = []
        lock.lock()
        if isStdout {
            if case .lines = configuration.stdout { stdoutSplitter.finish { lines.append($0) } }
        } else {
            stderrSplitter.finish { lines.append($0) }
            for line in lines { stderrRing.append(line) }
        }
        lock.unlock()
        // The last line reaches the callback before the stream counts as closed, so run() can't
        // return ahead of it.
        deliver(lines, isStdout: isStdout)
        lock.withLock {
            if isStdout { stdoutOpen = false } else { stderrOpen = false }
        }
        finishIfDone()
    }

    private func deliver(_ lines: [String], isStdout: Bool) {
        guard !lines.isEmpty, let callback = isStdout ? onStdoutLine : onStderrLine else { return }
        for line in lines { callback(line) }
    }

    // MARK: Completion

    private func finishIfDone() {
        lock.lock()
        guard finished == nil, reaped, !stdoutOpen, !stderrOpen else {
            lock.unlock()
            return
        }
        let status = waitStatus
        let exited = (status & 0x7f) == 0
        let result = ChildProcessResult(
            exitCode: exited ? (status >> 8) & 0xff : nil,
            signal: exited ? nil : status & 0x7f,
            stdout: stdoutData,
            stdoutOverflow: overflow,
            stderrLines: stderrRing.lines,
            timedOut: timedOut)
        finished = result
        let waiting = continuation
        continuation = nil
        let pendingTimer = timer
        timer = nil
        lock.unlock()
        pendingTimer?.cancel()
        waiting?.resume(returning: result)
    }

    func result() async -> ChildProcessResult {
        await withCheckedContinuation { (cont: CheckedContinuation<ChildProcessResult, Never>) in
            lock.lock()
            if let finished {
                lock.unlock()
                cont.resume(returning: finished)
            } else {
                continuation = cont
                lock.unlock()
            }
        }
    }

    // MARK: Stopping

    /// Cancel or pause (see `stop(timedOut:)`).
    func requestStop() {
        stop(timedOut: false)
    }

    /// SIGINT → wait → SIGTERM → wait → SIGKILL, to the whole process group. When the child is
    /// already gone (a straggler holds a pipe open), the readers stop instead, as soon as the
    /// child's own output is read; the result is then the child's own and not marked as timed out.
    private func stop(timedOut timeout: Bool) {
        lock.lock()
        if reaped {
            abandonPipes = true
            lock.unlock()
            return
        }
        if timeout { timedOut = true }
        if stopRequested {
            lock.unlock()
            return
        }
        stopRequested = true
        lock.unlock()
        let policy = configuration.termination
        Task.detached { [self] in
            signalGroup(SIGINT)
            if await waitForExit(seconds: policy.interruptGrace) { return }
            signalGroup(SIGTERM)
            if await waitForExit(seconds: policy.terminateGrace) { return }
            signalGroup(SIGKILL)
        }
    }

    private func signalGroup(_ signal: Int32) {
        lock.lock()
        if !reaped { kill(-pid, signal) }
        lock.unlock()
    }

    private func waitForExit(seconds: TimeInterval) async -> Bool {
        let deadline = Date().addingTimeInterval(max(0, seconds))
        while Date() < deadline {
            if isReaped { return true }
            try? await Task.sleep(nanoseconds: 25_000_000)
        }
        return isReaped
    }

    private var isReaped: Bool {
        lock.lock()
        defer { lock.unlock() }
        return reaped
    }
}
