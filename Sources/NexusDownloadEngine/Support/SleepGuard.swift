import Foundation

/// Keeps the Mac from idle-sleeping while downloads run (B26). Uses a ProcessInfo activity with
/// `.idleSystemSleepDisabled` only: the display can still sleep and closing the lid still sleeps.
/// `begin`/`end` are injectable for tests.
final class SleepGuard: @unchecked Sendable {
    private let lock = NSLock()
    private var token: (any NSObjectProtocol)?
    private let begin: @Sendable () -> any NSObjectProtocol
    private let end: @Sendable (any NSObjectProtocol) -> Void

    init(begin: @escaping @Sendable () -> any NSObjectProtocol = {
             ProcessInfo.processInfo.beginActivity(options: [.idleSystemSleepDisabled],
                                                   reason: "Nexus Download Manager is downloading")
         },
         end: @escaping @Sendable (any NSObjectProtocol) -> Void = { ProcessInfo.processInfo.endActivity($0) }) {
        self.begin = begin
        self.end = end
    }

    var isHolding: Bool { lock.withLock { token != nil } }

    /// Holds the assertion while `active` is true.
    func update(active: Bool) {
        lock.lock(); defer { lock.unlock() }
        if active, token == nil { token = begin() }
        if !active, let t = token { end(t); token = nil }
    }

    deinit { if let token { end(token) } }
}
