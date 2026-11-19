import CLibtorrentBridge
import Foundation
import NexusCore

/// Owns one libtorrent session (via the C bridge) and its alert pump.
///
/// Thread-safety (`@unchecked Sendable`): the only mutable state is `handle`, guarded by
/// `lock`, a `pthread_rwlock`. Every bridge call holds the *read* lock for its duration
/// (the bridge itself is thread-safe for concurrent calls), and ``close()`` takes the
/// *write* lock before `nx_session_destroy`, so no call can race with destruction. The
/// alert pump releases the read lock between bounded waits (≤ 250 ms), so `close()` never
/// waits long.
final class TorrentSession: @unchecked Sendable {
    private var handle: OpaquePointer?
    private let lock = ReadWriteLock()
    private let pumpState = PumpState()

    init(config: SessionConfig) throws {
        var created: OpaquePointer?
        var err = ErrorBuffer()
        let rc = config.withCConfig { c in
            err.call { nx_session_create(&c, &created, $0, $1) }
        }
        guard rc == NX_OK.rawValue, let created else {
            throw BridgeError.make(rc, err.message, context: "create session")
        }
        handle = created
    }

    deinit {
        if let handle { nx_session_destroy(handle) }
    }

    /// Runs `body` with the live handle under the read lock; throws when closed.
    private func with<R>(_ body: (OpaquePointer) throws -> R) throws -> R {
        try lock.read {
            guard let h = handle else { throw NexusError.torrent("torrent session is not running") }
            return try body(h)
        }
    }

    /// Runs a simple status-code call for one torrent.
    private func simple(_ infoHash: String, _ body: (OpaquePointer, UnsafePointer<CChar>) -> Int32) throws {
        let rc = try with { h in infoHash.withCString { body(h, $0) } }
        guard rc == NX_OK.rawValue else { throw BridgeError.make(rc, "", context: infoHash) }
    }

    var isClosed: Bool { lock.read { handle == nil } }

    /// Stops the alert pump and destroys the session (blocks while libtorrent shuts down).
    func close() {
        pumpState.stop()
        let h: OpaquePointer? = lock.write {
            let current = handle
            handle = nil
            return current
        }
        if let h { nx_session_destroy(h) }
    }

    // MARK: - Alert pump

    /// Starts a dedicated thread that blocks in `nx_session_wait_for_alert` and forwards
    /// converted alerts. The stream finishes when the session closes. Call once.
    func startAlertPump() -> AsyncStream<BridgeAlert> {
        let (stream, continuation) = AsyncStream<BridgeAlert>.makeStream(bufferingPolicy: .unbounded)
        let thread = Thread { [weak self] in
            while let self, self.pumpState.isRunning {
                let batch: [BridgeAlert]? = try? self.with { h in
                    guard nx_session_wait_for_alert(h, 250) == 1 else { return [] }
                    var raw: UnsafeMutablePointer<nx_alert>?
                    var count = 0
                    guard nx_session_pop_alerts(h, &raw, &count) == NX_OK.rawValue, let raw else { return [] }
                    defer { nx_alert_array_free(raw, count) }
                    return (0..<count).compactMap { BridgeAlert(raw[$0]) }
                }
                guard let batch else { break }  // session closed
                for alert in batch { continuation.yield(alert) }
            }
            continuation.finish()
        }
        thread.name = "nexus.torrent.alerts"
        thread.qualityOfService = .utility
        thread.start()
        return stream
    }

    // MARK: - Session

    func apply(config: SessionConfig) throws {
        var err = ErrorBuffer()
        let rc = try with { h in config.withCConfig { c in err.call { nx_session_apply_config(h, &c, $0, $1) } } }
        guard rc == NX_OK.rawValue else { throw BridgeError.make(rc, err.message, context: "apply settings") }
    }

    func saveState() throws -> Data {
        var err = ErrorBuffer()
        return try with { h in
            var ptr: UnsafeMutablePointer<UInt8>?
            var len = 0
            let rc = err.call { nx_session_save_state(h, &ptr, &len, $0, $1) }
            guard rc == NX_OK.rawValue else { throw BridgeError.make(rc, err.message, context: "save state") }
            return takeBytes(ptr, len)
        }
    }

    func listenInfo() -> (isListening: Bool, port: Int) {
        (try? with { h -> (Bool, Int) in
            var listening: Int32 = 0
            var port: Int32 = 0
            _ = nx_session_listen_info(h, &listening, &port)
            return (listening != 0, Int(port))
        }) ?? (false, 0)
    }

    func postStats() {
        _ = try? with { nx_session_post_stats($0) }
    }

    // MARK: - Adding

    struct AddOptions: Sendable {
        var savePath: String?
        var paused = false
        var autoManaged = true
        var sequential = false
        var dontDownload = false
        var filePriorities: [UInt8] = []
        var downloadLimit: Int64 = 0
        var uploadLimit: Int64 = 0
        var maxConnections = 0
        var maxUploads = 0
    }

    func addMagnet(_ uri: String, options: AddOptions) throws -> BridgeAddResult {
        try add(options: options, context: "add magnet") { h, p, out, e, l in
            uri.withCString { nx_add_magnet(h, $0, p, out, e, l) }
        }
    }

    func addTorrent(_ data: Data, options: AddOptions) throws -> BridgeAddResult {
        try add(options: options, context: "add torrent") { h, p, out, e, l in
            data.withUnsafeBytes { raw in
                nx_add_torrent_bytes(h, raw.bindMemory(to: UInt8.self).baseAddress, raw.count, p, out, e, l)
            }
        }
    }

    func addResumeData(_ data: Data, options: AddOptions) throws -> BridgeAddResult {
        try add(options: options, context: "restore torrent") { h, p, out, e, l in
            data.withUnsafeBytes { raw in
                nx_add_resume_data(h, raw.bindMemory(to: UInt8.self).baseAddress, raw.count, p, out, e, l)
            }
        }
    }

    private func add(
        options: AddOptions, context: String,
        _ call: (OpaquePointer, UnsafePointer<nx_add_params>, UnsafeMutablePointer<nx_add_result>,
                 UnsafeMutablePointer<CChar>, Int) -> Int32
    ) throws -> BridgeAddResult {
        var err = ErrorBuffer()
        var result = nx_add_result()
        let rc: Int32 = try with { h in
            let strings = CStringBag()
            defer { strings.free() }
            var p = nx_add_params()
            p.save_path = strings.add(options.savePath)
            var flags: Int32 = 0
            if options.paused { flags |= Int32(NX_ADD_PAUSED) }
            if options.autoManaged { flags |= Int32(NX_ADD_AUTO_MANAGED) }
            if options.sequential { flags |= Int32(NX_ADD_SEQUENTIAL) }
            if options.dontDownload { flags |= Int32(NX_ADD_DONT_DOWNLOAD) }
            p.flags = flags
            p.download_limit = TorrentRateLimiter.clamp(options.downloadLimit)
            p.upload_limit = TorrentRateLimiter.clamp(options.uploadLimit)
            p.max_connections = Int32(clamping: options.maxConnections)
            p.max_uploads = Int32(clamping: options.maxUploads)
            return options.filePriorities.withUnsafeBufferPointer { prios in
                p.file_priorities = prios.baseAddress
                p.file_priorities_count = prios.count
                return err.call { e, l in call(h, &p, &result, e, l) }
            }
        }
        guard rc == NX_OK.rawValue else { throw BridgeError.make(rc, err.message, context: context) }
        let v1 = cTupleString(result.info_hash_v1)
        let v2 = cTupleString(result.info_hash_v2)
        return BridgeAddResult(infoHash: cTupleString(result.info_hash), infoHashV1: v1.isEmpty ? nil : v1,
                               infoHashV2: v2.isEmpty ? nil : v2)
    }

    // MARK: - Control

    func pause(_ ih: String) throws { try simple(ih) { nx_torrent_pause($0, $1) } }
    func resume(_ ih: String) throws { try simple(ih) { nx_torrent_resume($0, $1) } }
    func remove(_ ih: String, deleteFiles: Bool) throws {
        try simple(ih) { nx_torrent_remove($0, $1, deleteFiles ? 1 : 0) }
    }
    func recheck(_ ih: String) throws { try simple(ih) { nx_torrent_force_recheck($0, $1) } }
    func reannounce(_ ih: String) throws { try simple(ih) { nx_torrent_force_reannounce($0, $1) } }
    func setSequential(_ ih: String, _ on: Bool) throws {
        try simple(ih) { nx_torrent_set_sequential($0, $1, on ? 1 : 0) }
    }
    func setLimits(_ ih: String, download: Int64, upload: Int64) throws {
        try simple(ih) {
            nx_torrent_set_limits($0, $1, TorrentRateLimiter.clamp(download), TorrentRateLimiter.clamp(upload))
        }
    }
    func setMaxConnections(_ ih: String, _ n: Int) throws {
        try simple(ih) { nx_torrent_set_max_connections($0, $1, Int32(clamping: n)) }
    }
    func setMaxUploads(_ ih: String, _ n: Int) throws {
        try simple(ih) { nx_torrent_set_max_uploads($0, $1, Int32(clamping: n)) }
    }
    func queueMove(_ ih: String, _ move: nx_queue_move) throws {
        try simple(ih) { nx_torrent_queue_move($0, $1, Int32(move.rawValue)) }
    }
    func saveResumeData(_ ih: String) throws { try simple(ih) { nx_torrent_save_resume_data($0, $1) } }
    func clearPeers(_ ih: String) throws { try simple(ih) { nx_torrent_clear_peers($0, $1) } }

    func setFilePriorities(_ ih: String, _ priorities: [UInt8]) throws {
        try simple(ih) { h, c in
            priorities.withUnsafeBufferPointer { nx_torrent_set_file_priorities(h, c, $0.baseAddress, $0.count) }
        }
    }

    func addTracker(_ ih: String, url: String, tier: Int) throws {
        var err = ErrorBuffer()
        let rc = try with { h in
            ih.withCString { c in url.withCString { u in
                err.call { nx_torrent_add_tracker(h, c, u, Int32(clamping: tier), $0, $1) }
            } }
        }
        guard rc == NX_OK.rawValue else { throw BridgeError.make(rc, err.message, context: "add tracker") }
    }

    func connectPeer(_ ih: String, ip: String, port: Int) throws {
        var err = ErrorBuffer()
        let rc = try with { h in
            ih.withCString { c in ip.withCString { i in
                err.call { nx_torrent_connect_peer(h, c, i, Int32(clamping: port), $0, $1) }
            } }
        }
        guard rc == NX_OK.rawValue else { throw BridgeError.make(rc, err.message, context: "connect peer") }
    }

    func exportTorrent(_ ih: String) throws -> Data {
        var err = ErrorBuffer()
        return try with { h in
            var ptr: UnsafeMutablePointer<UInt8>?
            var len = 0
            let rc = ih.withCString { c in err.call { nx_torrent_export_torrent(h, c, &ptr, &len, $0, $1) } }
            guard rc == NX_OK.rawValue else { throw BridgeError.make(rc, err.message, context: "export torrent") }
            return takeBytes(ptr, len)
        }
    }

    // MARK: - Queries

    func status(_ ih: String) -> BridgeStatus? {
        try? with { h in
            var s = nx_torrent_status()
            let rc = ih.withCString { nx_torrent_get_status(h, $0, &s) }
            defer { nx_torrent_status_free_fields(&s) }
            return rc == NX_OK.rawValue ? BridgeStatus(s) : nil
        } ?? nil
    }

    func allStatuses() -> [BridgeStatus] {
        (try? with { h -> [BridgeStatus] in
            var ptr: UnsafeMutablePointer<nx_torrent_status>?
            var count = 0
            guard nx_session_get_all_status(h, &ptr, &count) == NX_OK.rawValue, let ptr else { return [] }
            defer { nx_torrent_status_array_free(ptr, count) }
            return (0..<count).map { BridgeStatus(ptr[$0]) }
        }) ?? []
    }

    /// Files with live progress; nil when metadata is not known yet.
    func files(_ ih: String) -> [BridgeFile]? {
        try? with { h -> [BridgeFile]? in
            var ptr: UnsafeMutablePointer<nx_file_info>?
            var count = 0
            let rc = ih.withCString { nx_torrent_get_files(h, $0, &ptr, &count) }
            guard rc == NX_OK.rawValue else { return nil }
            guard let ptr else { return [] }
            defer { nx_file_info_array_free(ptr, count) }
            return (0..<count).map { BridgeFile(index: $0, ptr[$0]) }
        } ?? nil
    }

    func peers(_ ih: String) -> [BridgePeer] {
        (try? with { h -> [BridgePeer] in
            var ptr: UnsafeMutablePointer<nx_peer_info>?
            var count = 0
            let rc = ih.withCString { nx_torrent_get_peers(h, $0, &ptr, &count) }
            guard rc == NX_OK.rawValue, let ptr else { return [] }
            defer { nx_peer_info_array_free(ptr, count) }
            return (0..<count).map { BridgePeer(ptr[$0]) }
        }) ?? []
    }

    func trackers(_ ih: String) -> [BridgeTracker]? {
        try? with { h -> [BridgeTracker]? in
            var ptr: UnsafeMutablePointer<nx_tracker_info>?
            var count = 0
            let rc = ih.withCString { nx_torrent_get_trackers(h, $0, &ptr, &count) }
            guard rc == NX_OK.rawValue else { return nil }
            guard let ptr else { return [] }
            defer { nx_tracker_info_array_free(ptr, count) }
            return (0..<count).map { BridgeTracker(ptr[$0]) }
        } ?? nil
    }

    func pieces(_ ih: String) -> TorrentPieceMap? {
        try? with { h -> TorrentPieceMap? in
            var info = nx_piece_info()
            let rc = ih.withCString { nx_torrent_get_pieces(h, $0, &info) }
            defer { nx_piece_info_free_fields(&info) }
            guard rc == NX_OK.rawValue else { return nil }
            return PieceManager.map(from: info)
        } ?? nil
    }

    func metadata(_ ih: String) -> TorrentMetadataInfo? {
        try? with { h -> TorrentMetadataInfo? in
            var m = nx_metadata()
            var err = ErrorBuffer()
            let rc = ih.withCString { c in err.call { nx_torrent_get_metadata(h, c, &m, $0, $1) } }
            defer { nx_metadata_free_fields(&m) }
            return rc == NX_OK.rawValue ? MetadataConverter.convert(m) : nil
        } ?? nil
    }
}

/// Fixed-size error buffer passed to bridge calls.
struct ErrorBuffer {
    private var storage = [CChar](repeating: 0, count: 512)

    mutating func call(_ body: (UnsafeMutablePointer<CChar>, Int) -> Int32) -> Int32 {
        storage.withUnsafeMutableBufferPointer { buf in
            guard let base = buf.baseAddress else { return Int32(NX_ERR_INTERNAL.rawValue) }
            return body(base, buf.count)
        }
    }

    var message: String {
        storage.withUnsafeBufferPointer { buf in
            let bytes = buf.prefix(while: { $0 != 0 }).map { UInt8(bitPattern: $0) }
            return String(decoding: bytes, as: UTF8.self)
        }
    }
}

/// Copies and frees a bridge-allocated byte buffer.
func takeBytes(_ ptr: UnsafeMutablePointer<UInt8>?, _ len: Int) -> Data {
    guard let ptr else { return Data() }
    defer { nx_free(ptr) }
    return Data(bytes: ptr, count: len)
}

/// Pump run flag (lock-protected).
private final class PumpState: @unchecked Sendable {
    private let lock = NSLock()
    private var running = true
    var isRunning: Bool { lock.withLock { running } }
    func stop() { lock.withLock { running = false } }
}
