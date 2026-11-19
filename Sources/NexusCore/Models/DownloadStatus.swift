import Foundation

/// Lifecycle state of an HTTP/HTTPS/FTP/media download.
///
/// Transitions are validated by ``DownloadStateMachine``; every component that
/// changes a download's status must go through it so invalid transitions are
/// rejected consistently.
public enum DownloadStatus: String, Codable, Sendable, CaseIterable, Hashable {
    case created
    case queued
    case connecting
    case downloading
    case pausing
    case paused
    case resuming
    case verifying
    case completed
    case failed
    case cancelled

    /// The download currently owns network/disk resources.
    public var isActive: Bool {
        switch self {
        case .connecting, .downloading, .pausing, .resuming, .verifying: return true
        default: return false
        }
    }

    /// Finished states that require explicit user action to leave.
    public var isFinished: Bool { self == .completed || self == .cancelled }

    public var canPause: Bool {
        switch self {
        case .queued, .connecting, .downloading, .resuming: return true
        default: return false
        }
    }

    public var canResume: Bool { self == .paused || self == .failed || self == .created }

    public var canRetry: Bool { self == .failed || self == .cancelled }

    public var displayName: String {
        switch self {
        case .created: return "Created"
        case .queued: return "Queued"
        case .connecting: return "Connecting"
        case .downloading: return "Downloading"
        case .pausing: return "Pausing"
        case .paused: return "Paused"
        case .resuming: return "Resuming"
        case .verifying: return "Verifying"
        case .completed: return "Completed"
        case .failed: return "Failed"
        case .cancelled: return "Cancelled"
        }
    }
}

/// Explicit, table-driven state machine for downloads.
public enum DownloadStateMachine {
    public static let transitions: [DownloadStatus: Set<DownloadStatus>] = [
        .created: [.queued, .connecting, .paused, .failed, .cancelled],
        .queued: [.connecting, .paused, .failed, .cancelled],
        .connecting: [.downloading, .verifying, .pausing, .paused, .queued, .failed, .cancelled],
        .downloading: [.connecting, .pausing, .paused, .queued, .verifying, .failed, .cancelled],
        .pausing: [.paused, .failed, .cancelled],
        .paused: [.resuming, .queued, .failed, .cancelled],
        .resuming: [.connecting, .downloading, .queued, .paused, .failed, .cancelled],
        .verifying: [.completed, .failed, .cancelled],
        .completed: [.verifying, .queued],
        .failed: [.queued, .resuming, .connecting, .cancelled],
        .cancelled: [.queued],
    ]

    public static func canTransition(from: DownloadStatus, to: DownloadStatus) -> Bool {
        if from == to { return false }
        return transitions[from]?.contains(to) ?? false
    }

    /// Validates a transition, throwing ``NexusError/invalidStateTransition(from:to:)`` when not permitted.
    public static func validate(from: DownloadStatus, to: DownloadStatus) throws {
        guard canTransition(from: from, to: to) else {
            throw NexusError.invalidStateTransition(from: from.rawValue, to: to.rawValue)
        }
    }

    /// State a download should be restored to after the application restarts.
    /// Work that was in flight is paused (or re-queued) — never silently lost.
    public static func recoveredState(for status: DownloadStatus, autoResume: Bool) -> DownloadStatus {
        switch status {
        case .connecting, .downloading, .resuming, .queued:
            return autoResume ? .queued : .paused
        case .pausing:
            return .paused
        case .verifying:
            return .queued // re-verify by re-running the completion path
        case .created, .paused, .completed, .failed, .cancelled:
            return status
        }
    }
}
