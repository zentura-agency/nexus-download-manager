import Darwin
import Foundation
import NexusCore
import os

/// Thread-based core of ``IPCServer``: owns the listening descriptor, runs the accept
/// loop on a dedicated thread and serves each connection on its own thread (bounded by
/// ``IPCServer/Configuration/maxConnections``). Blocking I/O never touches the Swift
/// concurrency thread pool; handlers run as tasks and are awaited with a timeout.
final class IPCListener: Sendable {
    private struct State {
        var stopped = false
        var connections: Set<Int32> = []
        var acceptedCount = 0
        var rejectedPeers = 0
    }

    let configuration: IPCServer.Configuration
    let handler: IPCServer.Handler
    private let listenFD: Int32
    private let wakeRead: Int32
    private let wakeWrite: Int32
    private let state = OSAllocatedUnfairLock(initialState: State())

    init(listenFD: Int32, configuration: IPCServer.Configuration, handler: @escaping IPCServer.Handler) throws {
        var fds: [Int32] = [0, 0]
        guard pipe(&fds) == 0 else { throw FileDescriptorIO.posixError("pipe") }
        self.listenFD = listenFD
        self.wakeRead = fds[0]
        self.wakeWrite = fds[1]
        self.configuration = configuration
        self.handler = handler
        _ = fcntl(fds[0], F_SETFD, FD_CLOEXEC)
        _ = fcntl(fds[1], F_SETFD, FD_CLOEXEC)
    }

    var activeConnectionCount: Int { state.withLock { $0.connections.count } }
    var rejectedPeerCount: Int { state.withLock { $0.rejectedPeers } }
    var isStopped: Bool { state.withLock { $0.stopped } }

    /// Starts the accept loop thread.
    func startAccepting() {
        let thread = Thread { [self] in self.acceptLoop() }
        thread.name = "com.nexusdm.ipc.accept"
        thread.stackSize = 512 * 1024
        thread.start()
    }

    /// Stops accepting, wakes the accept thread and shuts down active connections.
    func shutdown() {
        // Shut connections down while holding the lock: a descriptor is removed from the
        // set (under the lock) before its thread closes it, so it cannot have been reused.
        let wasRunning: Bool = state.withLock { s in
            guard !s.stopped else { return false }
            s.stopped = true
            for fd in s.connections { _ = Darwin.shutdown(fd, SHUT_RDWR) }
            // The accept thread closes the pipe under the same lock, after `stopped` is set.
            var byte: UInt8 = 1
            _ = write(wakeWrite, &byte, 1)
            return true
        }
        if wasRunning { NexusLog.browser.info("IPC listener stopping") }
    }

    // MARK: - Accept loop

    private func acceptLoop() {
        defer {
            close(listenFD)
            state.withLock { _ in
                close(wakeRead)
                close(wakeWrite)
            }
        }
        while !isStopped {
            var fds = [pollfd(fd: listenFD, events: Int16(POLLIN), revents: 0),
                       pollfd(fd: wakeRead, events: Int16(POLLIN), revents: 0)]
            let rc = poll(&fds, 2, -1)
            if rc < 0 {
                if errno != EINTR {
                    NexusLog.browser.error("IPC poll failed: \(String(cString: strerror(errno)), privacy: .public)")
                    usleep(100_000)
                }
                continue
            }
            if isStopped { return }
            if fds[1].revents != 0 { continue }
            guard fds[0].revents & Int16(POLLIN) != 0 else { continue }
            let client = accept(listenFD, nil, nil)
            if client < 0 {
                if errno == EINTR || errno == EAGAIN || errno == ECONNABORTED { continue }
                NexusLog.browser.error("IPC accept failed: \(String(cString: strerror(errno)), privacy: .public)")
                continue
            }
            admit(client)
        }
    }

    private func admit(_ fd: Int32) {
        UnixSocket.configure(fd)
        UnixSocket.setNonBlocking(fd, true)
        guard let uid = UnixSocket.peerUID(fd), uid == configuration.allowedUID else {
            state.withLock { $0.rejectedPeers += 1 }
            NexusLog.browser.error("IPC connection from a different user rejected")
            close(fd)
            return
        }
        let admitted: Bool = state.withLock { s in
            guard !s.stopped, s.connections.count < configuration.maxConnections else { return false }
            s.connections.insert(fd)
            s.acceptedCount += 1
            return true
        }
        guard admitted else {
            NexusLog.browser.notice("IPC connection limit reached; connection dropped")
            close(fd)
            return
        }
        let thread = Thread { [self] in self.serve(fd) }
        thread.name = "com.nexusdm.ipc.connection"
        thread.stackSize = 512 * 1024
        thread.start()
    }

    // MARK: - Connection

    private func serve(_ fd: Int32) {
        defer {
            state.withLock { _ = $0.connections.remove(fd) }
            close(fd)
        }
        var reader = NativeMessageReader(fileDescriptor: fd, maxMessageBytes: configuration.maxMessageBytes)
        let writer = NativeMessageWriter(fileDescriptor: fd, maxMessageBytes: configuration.maxMessageBytes)
        var handled = 0
        while !isStopped, handled < configuration.maxMessagesPerConnection {
            let request: Data
            do {
                guard let message = try reader.next(deadline: FileDescriptorIO.deadline(after: configuration.readTimeout)) else {
                    return
                }
                request = message
            } catch {
                NexusLog.browser.notice("IPC connection closed: \(String(describing: error), privacy: .public)")
                return
            }
            guard let response = runHandler(request) else {
                NexusLog.browser.error("IPC handler timed out")
                return
            }
            do {
                try writer.write(response, deadline: FileDescriptorIO.deadline(after: configuration.writeTimeout))
            } catch {
                NexusLog.browser.notice("IPC response write failed: \(String(describing: error), privacy: .public)")
                return
            }
            handled += 1
        }
    }

    /// Runs the async handler and waits (on this dedicated thread) up to the handler timeout.
    private func runHandler(_ request: Data) -> Data? {
        let box = OSAllocatedUnfairLock<Data?>(initialState: nil)
        let done = DispatchSemaphore(value: 0)
        let handler = self.handler
        let task = Task.detached {
            let response = await handler(request)
            box.withLock { $0 = response }
            done.signal()
        }
        let timeout = DispatchTime.now() + configuration.handlerTimeout
        if done.wait(timeout: timeout) == .timedOut {
            task.cancel()
            return nil
        }
        return box.withLock { $0 }
    }
}
