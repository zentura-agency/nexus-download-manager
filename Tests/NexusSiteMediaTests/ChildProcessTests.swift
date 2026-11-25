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
}

final class LockedLines: @unchecked Sendable {
    private let lock = NSLock()
    private var lines: [String] = []
    func append(_ line: String) { lock.withLock { lines.append(line) } }
    var values: [String] { lock.withLock { lines } }
}
