import Foundation
import Network
import os

/// Minimal HTTP BitTorrent tracker for tests, listening on `127.0.0.1` (ephemeral port).
///
/// Supports `GET /announce` (binary `info_hash` / `peer_id` percent-encoded, `port`,
/// `event`, `left`, `compact=1`) and `GET /scrape`. Responses are bencoded; peers are
/// returned in compact form (6 bytes per IPv4 peer) and never include the requester.
public final class LocalTracker: Sendable {
    public struct Peer: Sendable, Hashable {
        public var ip: String
        public var port: Int
        public var isSeed: Bool
    }

    private struct State {
        var listener: NWListener?
        var port: Int = 0
        /// info-hash hex -> peer key ("ip:port") -> peer
        var swarms: [String: [String: Peer]] = [:]
        var announces = 0
        var completed: [String: Int] = [:]
    }

    private let state = OSAllocatedUnfairLock(initialState: State())
    private let queue = DispatchQueue(label: "nexus.test.local-tracker")
    /// Announce interval returned to clients (seconds).
    public let interval: Int

    public init(interval: Int = 5) {
        self.interval = interval
    }

    /// Starts listening and returns the bound port.
    @discardableResult
    public func start() async throws -> Int {
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: params)
        listener.newConnectionHandler = { [weak self] connection in
            self?.accept(connection)
        }
        let port: Int = try await withCheckedThrowingContinuation { cont in
            let resumed = OSAllocatedUnfairLock(initialState: false)
            listener.stateUpdateHandler = { newState in
                let first: () -> Bool = { resumed.withLock { done in defer { done = true }; return !done } }
                switch newState {
                case .ready:
                    if first() { cont.resume(returning: Int(listener.port?.rawValue ?? 0)) }
                case .failed(let error):
                    if first() { cont.resume(throwing: error) }
                case .cancelled:
                    if first() { cont.resume(throwing: CancellationError()) }
                default:
                    break
                }
            }
            listener.start(queue: queue)
        }
        state.withLock {
            $0.listener = listener
            $0.port = port
        }
        return port
    }

    public func stop() {
        let listener = state.withLock { s -> NWListener? in
            let l = s.listener
            s.listener = nil
            return l
        }
        listener?.cancel()
    }

    public var port: Int { state.withLock { $0.port } }
    public var announceURL: String { "http://127.0.0.1:\(port)/announce" }
    public var announceCount: Int { state.withLock { $0.announces } }

    /// Peers currently registered for an info-hash (lowercase hex of the 20-byte hash).
    public func peers(forInfoHash hex: String) -> [Peer] {
        state.withLock { Array(($0.swarms[hex.lowercased()] ?? [:]).values) }
    }

    // MARK: - Connection handling

    private func accept(_ connection: NWConnection) {
        connection.start(queue: queue)
        receive(connection, buffer: Data())
    }

    private func receive(_ connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16 * 1024) { [weak self] data, _, isComplete, error in
            guard let self else { connection.cancel(); return }
            var buf = buffer
            if let data { buf.append(data) }
            if let end = buf.range(of: Data("\r\n\r\n".utf8)) {
                let head = buf.subdata(in: buf.startIndex..<end.lowerBound)
                let response = self.respond(toHead: head, remote: connection.endpoint)
                connection.send(content: response, completion: .contentProcessed { _ in connection.cancel() })
                return
            }
            if isComplete || error != nil || buf.count > 64 * 1024 {
                connection.cancel()
                return
            }
            self.receive(connection, buffer: buf)
        }
    }

    private func respond(toHead head: Data, remote: NWEndpoint) -> Data {
        guard let text = String(data: head, encoding: .isoLatin1),
              let requestLine = text.split(separator: "\r\n", omittingEmptySubsequences: false).first else {
            return httpResponse(status: "400 Bad Request", body: bencodeFailure("bad request"))
        }
        let parts = requestLine.split(separator: " ")
        guard parts.count >= 2, parts[0] == "GET" else {
            return httpResponse(status: "405 Method Not Allowed", body: bencodeFailure("GET only"))
        }
        let target = String(parts[1])
        let path = target.split(separator: "?", maxSplits: 1).first.map(String.init) ?? target
        let query = target.contains("?") ? String(target.split(separator: "?", maxSplits: 1)[1]) : ""
        let params = Self.parseQuery(query)
        switch path {
        case "/announce":
            return httpResponse(status: "200 OK", body: announce(params, remote: remote))
        case "/scrape":
            return httpResponse(status: "200 OK", body: scrape(params))
        default:
            return httpResponse(status: "404 Not Found", body: bencodeFailure("not found"))
        }
    }

    private func announce(_ params: [(String, [UInt8])], remote: NWEndpoint) -> Data {
        func value(_ key: String) -> [UInt8]? { params.first(where: { $0.0 == key })?.1 }
        guard let hash = value("info_hash"), hash.count == 20 else { return bencodeFailure("invalid info_hash") }
        guard let portBytes = value("port"), let port = Int(String(decoding: portBytes, as: UTF8.self)),
              (1...65535).contains(port) else { return bencodeFailure("invalid port") }
        let event = value("event").map { String(decoding: $0, as: UTF8.self) } ?? ""
        let left = value("left").flatMap { Int64(String(decoding: $0, as: UTF8.self)) } ?? 1
        var ip = "127.0.0.1"
        if case .hostPort(let host, _) = remote {
            switch host {
            case .ipv4(let a): ip = "\(a)"
            case .name(let n, _): ip = n
            default: break
            }
        }
        if let pct = ip.firstIndex(of: "%") { ip = String(ip[..<pct]) }
        let peerIP = ip
        let hex = hash.map { String(format: "%02x", $0) }.joined()
        let key = "\(peerIP):\(port)"
        let others: [Peer] = state.withLock { s in
            s.announces += 1
            if event == "stopped" {
                s.swarms[hex]?.removeValue(forKey: key)
            } else {
                s.swarms[hex, default: [:]][key] = Peer(ip: peerIP, port: port, isSeed: left == 0)
                if event == "completed" { s.completed[hex, default: 0] += 1 }
            }
            return (s.swarms[hex] ?? [:]).filter { $0.key != key }.map(\.value)
        }
        var compact = Data()
        for p in others {
            let octets = p.ip.split(separator: ".").compactMap { UInt8($0) }
            guard octets.count == 4 else { continue }
            compact.append(contentsOf: octets)
            compact.append(UInt8((p.port >> 8) & 0xff))
            compact.append(UInt8(p.port & 0xff))
        }
        let seeds = others.filter(\.isSeed).count
        var body = Data("d8:completei\(seeds)e10:incompletei\(others.count - seeds)e8:intervali\(interval)e5:peers".utf8)
        body.append(Data("\(compact.count):".utf8))
        body.append(compact)
        body.append(Data("e".utf8))
        return body
    }

    private func scrape(_ params: [(String, [UInt8])]) -> Data {
        let hashes = params.filter { $0.0 == "info_hash" && $0.1.count == 20 }.map(\.1)
        var body = Data("d5:filesd".utf8)
        for hash in hashes {
            let hex = hash.map { String(format: "%02x", $0) }.joined()
            let (complete, incomplete, downloaded) = state.withLock { s -> (Int, Int, Int) in
                let peers = Array((s.swarms[hex] ?? [:]).values)
                let seeds = peers.filter(\.isSeed).count
                return (seeds, peers.count - seeds, s.completed[hex] ?? 0)
            }
            body.append(Data("20:".utf8))
            body.append(contentsOf: hash)
            body.append(Data("d8:completei\(complete)e10:downloadedi\(downloaded)e10:incompletei\(incomplete)ee".utf8))
        }
        body.append(Data("ee".utf8))
        return body
    }

    // MARK: - Helpers

    private func httpResponse(status: String, body: Data) -> Data {
        var d = Data("HTTP/1.1 \(status)\r\nContent-Type: text/plain\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n".utf8)
        d.append(body)
        return d
    }

    private func bencodeFailure(_ reason: String) -> Data {
        Data("d14:failure reason\(reason.utf8.count):\(reason)e".utf8)
    }

    /// Splits a query string into (key, raw bytes) pairs, percent-decoding to bytes.
    static func parseQuery(_ query: String) -> [(String, [UInt8])] {
        query.split(separator: "&").compactMap { pair in
            let kv = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard let k = kv.first else { return nil }
            let key = String(decoding: percentDecode(Substring(k)), as: UTF8.self)
            let value = kv.count > 1 ? percentDecode(kv[1]) : []
            return (key, value)
        }
    }

    static func percentDecode(_ s: Substring) -> [UInt8] {
        var out: [UInt8] = []
        var bytes = Array(s.utf8)[...]
        while let b = bytes.popFirst() {
            if b == UInt8(ascii: "%"), bytes.count >= 2,
               let v = UInt8(String(decoding: bytes.prefix(2), as: UTF8.self), radix: 16) {
                out.append(v)
                bytes = bytes.dropFirst(2)
            } else if b == UInt8(ascii: "+") {
                out.append(UInt8(ascii: " "))
            } else {
                out.append(b)
            }
        }
        return out
    }
}
