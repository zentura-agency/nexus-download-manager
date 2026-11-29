import Darwin
import Foundation
import NexusCore
import NexusTestSupport
import Testing
@testable import NexusSiteMedia

@Suite("ChildProcess")
struct ChildProcessTests {
    static let quick = ChildTerminationPolicy(interruptGrace: 0.5, terminateGrace: 0.5)

    /// Writes a small shell script (test code) and returns its URL.
    func script(_ body: String, in dir: URL, name: String = "child.sh") throws -> URL {
        let url = dir.appendingPathComponent(name)
        try Data("#!/bin/sh\n\(body)\n".utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url
    }

    func config(_ exe: URL, _ args: [String] = [], dir: URL, timeout: TimeInterval? = nil,
                stdout: ChildProcessConfiguration.StdoutMode = .lines, maxLine: Int = 64 << 10) -> ChildProcessConfiguration {
        ChildProcessConfiguration(executable: exe, arguments: args, environment: ["PATH": "/usr/bin:/bin"],
                                  workingDirectory: dir, timeout: timeout, stdout: stdout, maxLineBytes: maxLine,
                                  termination: Self.quick)
    }

    @Test("Lines reach the callbacks; exit code and stderr tail are reported")
    func linesAndExitCode() async throws {
        try await TestPaths.withTempDirectory(prefix: "nxcp") { dir in
            let exe = try script("echo one\necho two\necho oops >&2\nprintf 'no-newline'\nexit 3", in: dir)
            let collected = LockedLines()
            let result = try await ChildProcess.run(config(exe, dir: dir), onStdoutLine: { collected.append($0) })
            #expect(collected.values == ["one", "two", "no-newline"])
            #expect(result.exitCode == 3)
            #expect(result.signal == nil)
            #expect(result.stderrLines == ["oops"])
            #expect(!result.timedOut)
        }
    }

    @Test("Arguments are passed as an array (no shell), the working directory is set")
    func argvAndCwd() async throws {
        try await TestPaths.withTempDirectory(prefix: "nxcp") { dir in
            let exe = try script("for a in \"$@\"; do echo \"[$a]\"; done\npwd", in: dir)
            let collected = LockedLines()
            _ = try await ChildProcess.run(config(exe, ["a b", "$(touch pwned)", "; rm -rf /", "--"], dir: dir),
                                           onStdoutLine: { collected.append($0) })
            #expect(collected.values.prefix(4) == ["[a b]", "[$(touch pwned)]", "[; rm -rf /]", "[--]"])
            #expect(collected.values.last.map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path } == dir.path)
            #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("pwned").path))
        }
    }

    @Test("Overlong lines are dropped, the next line is delivered")
    func lineCap() async throws {
        try await TestPaths.withTempDirectory(prefix: "nxcp") { dir in
            let exe = try script("head -c 5000 /dev/zero | tr '\\0' 'x'; echo; echo after", in: dir)
            let collected = LockedLines()
            _ = try await ChildProcess.run(config(exe, dir: dir, maxLine: 1024), onStdoutLine: { collected.append($0) })
            #expect(collected.values == ["after"])
        }
    }

    @Test("Capture mode keeps stdout; exceeding the cap kills the child and flags overflow")
    func captureCap() async throws {
        try await TestPaths.withTempDirectory(prefix: "nxcp") { dir in
            let small = try script("printf '{\"a\":1}'", in: dir, name: "small.sh")
            let ok = try await ChildProcess.run(config(small, dir: dir, stdout: .capture(maxBytes: 1024)))
            #expect(String(decoding: ok.stdout, as: UTF8.self) == "{\"a\":1}")
            #expect(!ok.stdoutOverflow)

            let big = try script("while :; do echo xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx; done", in: dir, name: "big.sh")
            let result = try await ChildProcess.run(config(big, dir: dir, stdout: .capture(maxBytes: 64 << 10)))
            #expect(result.stdoutOverflow)
            #expect(result.stdout.count <= 64 << 10)
            #expect(result.signal == SIGKILL)
        }
    }

    @Test("Timeout stops the child with SIGINT and reports timedOut")
    func timeout() async throws {
        try await TestPaths.withTempDirectory(prefix: "nxcp") { dir in
            let exe = try script("trap 'exit 130' INT\nwhile :; do sleep 0.05; done", in: dir)
            let started = Date()
            // A brand-new script can take ~0.4 s to start (macOS first-run checks); the timeout must
            // fire after the trap is installed.
            let result = try await ChildProcess.run(config(exe, dir: dir, timeout: 2))
            #expect(result.timedOut)
            #expect(result.exitCode == 130)
            #expect(Date().timeIntervalSince(started) < 5)
        }
    }

    @Test("A child ignoring SIGINT and SIGTERM is killed; grandchildren in its group die too")
    func escalationKillsGroup() async throws {
        try await TestPaths.withTempDirectory(prefix: "nxcp") { dir in
            let pidFile = dir.appendingPathComponent("grandchild.pid")
            let exe = try script("trap '' INT TERM\nsleep 1000 &\necho $! > '\(pidFile.path)'\nwhile :; do sleep 0.05; done", in: dir)
            let result = try await ChildProcess.run(config(exe, dir: dir, timeout: 2))
            #expect(result.signal == SIGKILL)
            let pid = pid_t(try String(contentsOf: pidFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
            #expect(pid > 0)
            #expect(await eventually(timeout: 3) { !processIsAlive(pid) })
        }
    }

    @Test("Cancelling the task sends SIGINT to the group, waits for exit, then throws CancellationError")
    func cancellation() async throws {
        try await TestPaths.withTempDirectory(prefix: "nxcp") { dir in
            let marker = dir.appendingPathComponent("sigint")
            let exe = try script("trap 'echo int > \"\(marker.path)\"; exit 130' INT\necho ready\nwhile :; do sleep 0.05; done", in: dir)
            let ready = LockedLines()
            let task = Task {
                try await ChildProcess.run(config(exe, dir: dir), onStdoutLine: { ready.append($0) })
            }
            #expect(await eventually { ready.values == ["ready"] })
            task.cancel()
            await #expect(throws: CancellationError.self) { _ = try await task.value }
            #expect(FileManager.default.fileExists(atPath: marker.path))
        }
    }

    @Test("Only the given environment is visible; only fds 0-2 are inherited; stdin is /dev/null")
    func environmentAndDescriptors() async throws {
        try await TestPaths.withTempDirectory(prefix: "nxcp") { dir in
            // A descriptor Nexus has open without close-on-exec must not leak into the child.
            let leaked = open("/dev/null", O_RDONLY)
            defer { close(leaked) }
            #expect(leaked > 2)
            // `ls` writes to a file, not through a command-substitution pipe (bash keeps that pipe open
            // as an extra descriptor, which would hide or fake a leak).
            let listing = dir.appendingPathComponent("fds.txt")
            let exe = try script("/usr/bin/env\n/bin/ls /dev/fd > '\(listing.path)'\necho FDS $(tr '\\n' ' ' < '\(listing.path)')\nread x && echo STDIN-HAD-DATA", in: dir)
            let collected = LockedLines()
            var configuration = config(exe, dir: dir)
            configuration.environment = ["PATH": "/usr/bin:/bin", "HOME": dir.path, "YTDLP_NO_PLUGINS": "1"]
            setenv("NEXUS_SECRET_PARENT_VAR", "leak", 1)
            defer { unsetenv("NEXUS_SECRET_PARENT_VAR") }
            _ = try await ChildProcess.run(configuration, onStdoutLine: { collected.append($0) })
            let env = collected.values.filter { $0.contains("=") }.compactMap { $0.split(separator: "=").first.map(String.init) }
            let shellAdded: Set<String> = ["PWD", "SHLVL", "_", "OLDPWD"]
            #expect(Set(env).subtracting(shellAdded) == ["PATH", "HOME", "YTDLP_NO_PLUGINS"])
            let fds = collected.values.first { $0.hasPrefix("FDS ") }?.split(separator: " ").dropFirst().map(String.init) ?? []
            // On macOS 27 `ls /dev/fd` itself opens two descriptors (3 and 4; measured from a clean
            // parent that passes only 0-2). Any descriptor leaked from Nexus would push those to 5+.
            #expect(Set(fds).isSubset(of: ["0", "1", "2", "3", "4"]), "\(fds)")
            #expect(Set(["0", "1", "2"]).isSubset(of: Set(fds)))
            #expect(!collected.values.contains("STDIN-HAD-DATA"))
        }
    }

    @Test("A missing program fails with a plain error")
    func missingProgram() async throws {
        let config = ChildProcessConfiguration(executable: URL(fileURLWithPath: "/nonexistent/yt-dlp"), arguments: [],
                                               environment: [:], workingDirectory: URL(fileURLWithPath: "/tmp"))
        await #expect(throws: NexusError.self) { _ = try await ChildProcess.run(config) }
    }

    @Test("LineSplitter and LineRing")
    func helpers() {
        var splitter = LineSplitter(maxLineBytes: 4)
        var out: [String] = []
        splitter.feed(Array("ab\r\ncdefgh\nij".utf8)) { out.append($0) }
        splitter.finish { out.append($0) }
        #expect(out == ["ab", "ij"])
        var ring = LineRing(maxBytes: 8)
        for line in ["aaa", "bbb", "ccc"] { ring.append(line) }
        #expect(ring.lines == ["bbb", "ccc"])
    }

    @Test("readableBytes counts what is waiting in a pipe (FIONREAD, which Swift doesn't import)")
    func readableBytesOnAPipe() {
        var fds: [Int32] = [-1, -1]
        #expect(pipe(&fds) == 0)
        defer { close(fds[0]); close(fds[1]) }
        #expect(readableBytes(fds[0]) == 0)
        let data = [UInt8](repeating: 0x78, count: 1000)
        #expect(write(fds[1], data, data.count) == 1000)
        #expect(readableBytes(fds[0]) == 1000)
        var sink = [UInt8](repeating: 0, count: 400)
        #expect(read(fds[0], &sink, 400) == 400)
        #expect(readableBytes(fds[0]) == 600)
        #expect(readableBytes(-1) == nil)
    }

    // MARK: Processes that outlive the child

    /// A child that starts a helper (Perl, test code), runs `child` and exits. The helper leaves the
    /// child's process group (setsid), so the group kill misses it, and keeps the inherited stdout
    /// and stderr open; `writes` is its loop.
    func straggler(_ writes: String, then child: String = "echo main-done", in dir: URL,
                   timeout: TimeInterval? = nil) throws -> (ChildProcessConfiguration, URL) {
        let helper = dir.appendingPathComponent("straggler.pl")
        try Data("""
        use POSIX qw(setsid); setsid() or die "setsid: $!"; select(STDERR); $| = 1;
        open(my $f, '>', "$ARGV[0].tmp") or die; print $f "$$\\n"; close($f); rename("$ARGV[0].tmp", $ARGV[0]);
        \(writes)
        """.utf8).write(to: helper)
        let pidFile = dir.appendingPathComponent("straggler.pid")
        let exe = try script("/usr/bin/perl \"$1\" \"$2\" &\nwhile [ ! -s \"$2\" ]; do sleep 0.01; done\n\(child)\nexit 0", in: dir)
        return (config(exe, [helper.path, pidFile.path], dir: dir, timeout: timeout), pidFile)
    }

    /// One stderr line a second for 20 s.
    static let chatty = #"for my $i (1..20) { sleep 1; print STDERR "tick $i\n"; }"#

    func killStraggler(_ pidFile: URL) {
        guard let text = try? String(contentsOf: pidFile, encoding: .utf8),
              let pid = pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines)), pid > 1 else { return }
        kill(pid, SIGKILL)
    }

    @Test("A process outside the group that keeps writing can't hold run() after the child exits; the timeout still ends it")
    func chattyStragglerStopsAtTimeout() async throws {
        try await TestPaths.withTempDirectory(prefix: "nxcp") { dir in
            let (cfg, pidFile) = try straggler(Self.chatty, in: dir, timeout: 3)
            defer { killStraggler(pidFile) }
            let out = LockedLines()
            let started = Date()
            let result = try await ChildProcess.run(cfg, onStdoutLine: { out.append($0) })
            let elapsed = Date().timeIntervalSince(started)
            #expect(result.exitCode == 0)
            // The child itself finished in time and all of its output was read.
            #expect(!result.timedOut)
            #expect(out.values == ["main-done"])
            #expect(elapsed < 8, "run() returned after \(elapsed) s")   // before the fix: ~20 s
        }
    }

    @Test("Cancelling after the child exited ends run() within seconds while a process outside the group keeps writing")
    func cancelAfterExitWithChattyStraggler() async throws {
        try await TestPaths.withTempDirectory(prefix: "nxcp") { dir in
            let (cfg, pidFile) = try straggler(Self.chatty, in: dir)
            defer { killStraggler(pidFile) }
            let out = LockedLines()
            let task = Task { try await ChildProcess.run(cfg, onStdoutLine: { out.append($0) }) }
            #expect(await eventually { out.values == ["main-done"] })
            try await Task.sleep(nanoseconds: 1_000_000_000)   // the child has exited and been reaped
            let cancelled = Date()
            task.cancel()
            let outcome = await task.result
            let elapsed = Date().timeIntervalSince(cancelled)
            #expect(elapsed < 3, "run() returned \(elapsed) s after the cancel")   // before the fix: ~19 s
            #expect(throws: CancellationError.self) { _ = try outcome.get() }
        }
    }

    @Test("A process outside the group that writes nonstop can't hold run() for long after the child exits")
    func nonstopStragglerIsBounded() async throws {
        try await TestPaths.withTempDirectory(prefix: "nxcp") { dir in
            // 64,000-byte blocks for 25 s: the pipe never stays empty, so the reader never waits in poll().
            let flood = #"my $b = (("x" x 99) . "\n") x 640; my $end = time + 25; while (time < $end) { syswrite(STDERR, $b) or exit 0; }"#
            let (cfg, pidFile) = try straggler(flood, in: dir)
            defer { killStraggler(pidFile) }
            let out = LockedLines()
            let started = Date()
            let result = try await ChildProcess.run(cfg, onStdoutLine: { out.append($0) })
            let elapsed = Date().timeIntervalSince(started)
            #expect(result.exitCode == 0)
            #expect(out.values == ["main-done"])
            #expect(elapsed < 14, "run() returned after \(elapsed) s")   // before the fix: ~25 s
        }
    }

    @Test("A slow callback still gets every line the child wrote when a process outside the group holds the pipes past the limit")
    func slowCallbackKeepsChildOutputPastTheLimit() async throws {
        try await TestPaths.withTempDirectory(prefix: "nxcp") { dir in
            // The first line holds the callback for 11 s, past the 10 s wait for stragglers, while
            // the child's other lines are still in the pipe.
            let lines = "i=1; while [ $i -le 2000 ]; do echo \"line $i\"; i=$((i+1)); done"
            let (cfg, pidFile) = try straggler(Self.chatty, then: lines, in: dir)
            defer { killStraggler(pidFile) }
            let out = LockedLines()
            let started = Date()
            let result = try await ChildProcess.run(cfg, onStdoutLine: { line in
                if line == "line 1" { Thread.sleep(forTimeInterval: 11) }
                out.append(line)
            })
            let elapsed = Date().timeIntervalSince(started)
            #expect(result.exitCode == 0)
            #expect(out.values.count == 2000)
            #expect(out.values.last == "line 2000")
            #expect(elapsed < 16, "run() returned after \(elapsed) s")   // before the fix: ~20 s
        }
    }

    @Test("The last line, without a newline, reaches the callback before run() returns")
    func lastLineBeforeReturn() async throws {
        try await TestPaths.withTempDirectory(prefix: "nxcp") { dir in
            // stdout closes 0.5 s before the child exits, so the exit is handled while the callback
            // still holds the last line.
            let exe = try script("printf 'first\\nlast'\nexec 1>&-\nsleep 0.5\nexit 0", in: dir)
            let collected = LockedLines()
            let result = try await ChildProcess.run(config(exe, dir: dir), onStdoutLine: { line in
                if line == "last" { Thread.sleep(forTimeInterval: 1.5) }
                collected.append(line)
            })
            #expect(result.exitCode == 0)
            #expect(collected.values == ["first", "last"])
        }
    }

    @Test("A process forked in the child's group while the child exits is killed too")
    func groupKillCatchesForkInProgress() async throws {
        try await TestPaths.withTempDirectory(prefix: "nxcp") { dir in
            // A loop in the child's group forks all the time, so the kill at the child's exit lands
            // during a fork. A single kill misses the new process, which then holds the pipes.
            let exe = try script("echo $$\n(while :; do /bin/sleep 30 & kill $! 2>/dev/null; done) &\n/bin/sleep 0.1\necho main\nexit 4", in: dir)
            var survivors: [String] = []
            for attempt in 0..<20 {
                let lines = LockedLines()
                let started = Date()
                let result = try await ChildProcess.run(config(exe, dir: dir), onStdoutLine: { lines.append($0) })
                let elapsed = Date().timeIntervalSince(started)
                #expect(result.exitCode == 4)
                guard let pgid = lines.values.first.flatMap({ pid_t($0) }), pgid > 1 else { continue }
                // The group id stays reserved while any member is alive, so this can only reach our group.
                if kill(-pgid, 0) == 0 {
                    kill(-pgid, SIGKILL)
                    survivors.append("run \(attempt): a member of the group was alive after run() (\(String(format: "%.1f", elapsed)) s)")
                    break   // each survivor costs pipeGrace before the fix
                }
            }
            #expect(survivors.isEmpty, "\(survivors)")
        }
    }
}

final class LockedLines: @unchecked Sendable {
    private let lock = NSLock()
    private var lines: [String] = []
    func append(_ line: String) { lock.withLock { lines.append(line) } }
    var values: [String] { lock.withLock { lines } }
}
