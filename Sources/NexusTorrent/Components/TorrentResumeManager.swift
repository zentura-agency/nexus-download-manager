import Foundation
import NexusCore

/// Tracks outstanding `save_resume_data` requests so shutdown can wait for every
/// `save_resume_data` / `save_resume_data_failed` alert (with a timeout).
///
/// Owned and mutated only by the ``TorrentManager`` actor.
struct TorrentResumeManager {
    private(set) var pending: Set<String> = []
    private var drainWaiter: CheckedContinuation<Void, Never>?
    private(set) var lastSaved: [String: Date] = [:]

    /// Requests resume data for `infoHash`; returns false when the request failed.
    @discardableResult
    mutating func request(_ infoHash: String, session: TorrentSession) -> Bool {
        do {
            try session.saveResumeData(infoHash)
            pending.insert(infoHash)
            return true
        } catch {
            NexusLog.torrent.debug("save_resume_data request failed: \(error.localizedDescription, privacy: .private)")
            return false
        }
    }

    /// Marks a request as answered (success or failure).
    mutating func completed(_ infoHash: String, success: Bool) {
        pending.remove(infoHash)
        if success { lastSaved[infoHash] = Date() }
        if pending.isEmpty, let waiter = drainWaiter {
            drainWaiter = nil
            waiter.resume()
        }
    }

    /// Installs the drain continuation (resumed when `pending` empties or on timeout).
    mutating func setDrainWaiter(_ c: CheckedContinuation<Void, Never>) {
        if pending.isEmpty {
            c.resume()
        } else {
            drainWaiter = c
        }
    }

    /// Gives up waiting (timeout): resumes the drain waiter exactly once.
    mutating func abandonWaiting() {
        if let waiter = drainWaiter {
            drainWaiter = nil
            let outstanding = pending.count
            NexusLog.torrent.error("Timed out waiting for resume data of \(outstanding, privacy: .public) torrent(s)")
            waiter.resume()
        }
        pending.removeAll()
    }

    mutating func forget(_ infoHash: String) {
        completed(infoHash, success: false)
        lastSaved.removeValue(forKey: infoHash)
    }
}
