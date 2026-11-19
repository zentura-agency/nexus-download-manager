import Testing
import Foundation
@testable import NexusCore

@Suite("Download state machine")
struct StateMachineTests {
    @Test("Happy path transitions are allowed")
    func happyPath() throws {
        let path: [DownloadStatus] = [.created, .queued, .connecting, .downloading, .verifying, .completed]
        for (a, b) in zip(path, path.dropFirst()) {
            try DownloadStateMachine.validate(from: a, to: b)
        }
    }

    @Test("Pause and resume path")
    func pauseResume() throws {
        let path: [DownloadStatus] = [.downloading, .pausing, .paused, .resuming, .connecting, .downloading]
        for (a, b) in zip(path, path.dropFirst()) {
            #expect(DownloadStateMachine.canTransition(from: a, to: b), "\(a) -> \(b)")
        }
    }

    @Test("Invalid transitions are rejected", arguments: [
        (DownloadStatus.completed, DownloadStatus.downloading),
        (.completed, .paused),
        (.cancelled, .downloading),
        (.paused, .completed),
        (.created, .completed),
        (.queued, .verifying),
        (.verifying, .downloading),
    ])
    func invalid(from: DownloadStatus, to: DownloadStatus) {
        #expect(!DownloadStateMachine.canTransition(from: from, to: to))
        #expect(throws: NexusError.self) { try DownloadStateMachine.validate(from: from, to: to) }
    }

    @Test("Self transitions are rejected")
    func selfTransition() {
        for s in DownloadStatus.allCases {
            #expect(!DownloadStateMachine.canTransition(from: s, to: s))
        }
    }

    @Test("Every state has an entry in the transition table")
    func tableComplete() {
        for s in DownloadStatus.allCases {
            #expect(DownloadStateMachine.transitions[s] != nil, "missing \(s)")
        }
    }

    @Test("Recovery maps in-flight states to paused/queued")
    func recovery() {
        #expect(DownloadStateMachine.recoveredState(for: .downloading, autoResume: true) == .queued)
        #expect(DownloadStateMachine.recoveredState(for: .downloading, autoResume: false) == .paused)
        #expect(DownloadStateMachine.recoveredState(for: .connecting, autoResume: false) == .paused)
        #expect(DownloadStateMachine.recoveredState(for: .pausing, autoResume: true) == .paused)
        #expect(DownloadStateMachine.recoveredState(for: .verifying, autoResume: false) == .queued)
        #expect(DownloadStateMachine.recoveredState(for: .completed, autoResume: true) == .completed)
        #expect(DownloadStateMachine.recoveredState(for: .failed, autoResume: true) == .failed)
        // Every recovered state must be reachable or identical.
        for s in DownloadStatus.allCases {
            for auto in [true, false] {
                let r = DownloadStateMachine.recoveredState(for: s, autoResume: auto)
                #expect(!r.isActive, "\(s) recovered to active \(r)")
            }
        }
    }
}
