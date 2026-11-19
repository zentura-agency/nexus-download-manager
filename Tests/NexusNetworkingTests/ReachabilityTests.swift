import Foundation
import Testing
@testable import NexusNetworking

@Suite("Network reachability")
struct ReachabilityTests {
    @Test("Monitor reports a status and finishes streams on stop")
    func monitor() async throws {
        let monitor = NetworkReachabilityMonitor()
        monitor.start()
        monitor.start() // idempotent
        let updates = monitor.updates()
        let first = Task { () -> Bool? in
            for await value in updates { return value }
            return nil
        }
        let timeout = Task {
            try await Task.sleep(nanoseconds: 5_000_000_000)
            first.cancel()
        }
        let value = await first.value
        timeout.cancel()
        guard let reported = value else {
            Issue.record("no reachability value within 5 s")
            return
        }
        #expect(reported == monitor.isSatisfied)
        _ = monitor.isExpensive
        monitor.stop()
        var ended = true
        for await _ in monitor.updates() { ended = false }
        #expect(ended)
    }
}
