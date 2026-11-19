import Foundation

extension LocalHTTPServer {
    /// Decision for one request, computed under the state lock.
    struct Plan: Sendable {
        var status: Int
        var headers: [(String, String)]
        var body: Data
        /// Abort the connection after this many body bytes (failure injection).
        var failAfter: Int?
        var bytesPerSecond: Int?
    }

    /// Serves requests on one connection until it closes.
    func serve(_ io: AsyncNWConnection) async {
        do {
            try await io.start()
            var buffer = Data()
            while true {
                guard let head = try await readHead(io, buffer: &buffer) else { return }
                let plan = makePlan(for: head)
                let keepAlive = head.wantsKeepAlive && plan.failAfter == nil
                let completed = try await write(plan, head: head, keepAlive: keepAlive, on: io)
                if !completed || !keepAlive { return }
            }
        } catch {
            return
        }
    }

    private func readHead(_ io: AsyncNWConnection, buffer: inout Data) async throws -> HTTPRequestHead? {
        while true {
            if let end = buffer.range(of: HTTPRequestHead.terminator) {
                let headData = buffer.subdata(in: buffer.startIndex..<end.lowerBound)
                buffer.removeSubrange(buffer.startIndex..<end.upperBound)
                guard let head = HTTPRequestHead.parse(headData) else { return nil }
                // Discard a request body if one was sent (not used by the tests).
                if let len = head.headers["content-length"].flatMap(Int.init), len > 0 {
                    while buffer.count < len {
                        guard let more = try await io.receive() else { return nil }
                        buffer.append(more)
                    }
                    buffer.removeSubrange(buffer.startIndex..<buffer.index(buffer.startIndex, offsetBy: len))
                }
                return head
            }
            guard buffer.count < 64 * 1024 else { return nil }
            guard let more = try await io.receive() else { return nil }
            buffer.append(more)
        }
    }

    /// Computes the response for `head` and records the request.
    func makePlan(for head: HTTPRequestHead) -> Plan {
        state.withLock { s -> Plan in
            let plan = Self.plan(for: head, resources: &s.resources)
            let record = RequestRecord(method: head.method, path: head.path, range: head.headers["range"],
                                       ifRange: head.headers["if-range"], headers: head.headers,
                                       status: plan.status)
            s.log[head.path, default: []].append(record)
            return plan
        }
    }

    private static func plan(for head: HTTPRequestHead, resources: inout [String: Resource]) -> Plan {
        guard var resource = resources[head.path] else {
            return Plan(status: 404, headers: [], body: Data(), failAfter: nil, bytesPerSecond: nil)
        }
        defer { resources[head.path] = resource }
        let o = resource.options

        if !resource.pendingStatuses.isEmpty {
            let status = resource.pendingStatuses.removeFirst()
            var headers: [(String, String)] = []
            if let ra = o.retryAfter { headers.append(("Retry-After", ra)) }
            return Plan(status: status, headers: headers, body: Data(), failAfter: nil, bytesPerSecond: nil)
        }
        if let target = o.redirectTo {
            return Plan(status: o.redirectStatus, headers: [("Location", target)], body: Data(),
                        failAfter: nil, bytesPerSecond: nil)
        }
        if let req = o.requiredHeader, head.headers[req.name.lowercased()] != req.value {
            return Plan(status: 401, headers: [], body: Data(), failAfter: nil, bytesPerSecond: nil)
        }
        let isHead = head.method == "HEAD"
        guard head.method == "GET" || (isHead && o.headAllowed) else {
            return Plan(status: 405, headers: [("Allow", o.headAllowed ? "GET, HEAD" : "GET")], body: Data(),
                        failAfter: nil, bytesPerSecond: nil)
        }

        let data = resource.data
        var headers: [(String, String)] = []
        headers.append(("Accept-Ranges", (o.supportsRanges || o.ignoreRange) ? "bytes" : "none"))
        if let etag = o.etag { headers.append(("ETag", etag)) }
        if let lm = o.lastModified { headers.append(("Last-Modified", lm)) }
        if let ct = o.contentType { headers.append(("Content-Type", ct)) }
        if let cd = o.contentDisposition { headers.append(("Content-Disposition", cd)) }
        for (k, v) in o.extraHeaders.sorted(by: { $0.key < $1.key }) { headers.append((k, v)) }

        var status = 200
        var body = data
        if o.supportsRanges, !o.ignoreRange, let rangeHeader = head.headers["range"],
           ifRangeMatches(head.headers["if-range"], options: o),
           let range = HTTPRequestHead.parseRange(rangeHeader, length: data.count) {
            switch range {
            case .unsatisfiable:
                return Plan(status: 416, headers: [("Content-Range", "bytes */\(data.count)")], body: Data(),
                            failAfter: nil, bytesPerSecond: nil)
            case .range(let a, let b):
                status = 206
                headers.append(("Content-Range", "bytes \(a)-\(b)/\(data.count)"))
                body = data.subdata(in: (data.startIndex + a)..<(data.startIndex + b + 1))
            }
        }
        var failAfter: Int?
        if !isHead, let limit = o.failAfterBytes, resource.remainingFailures > 0, limit < body.count {
            resource.remainingFailures -= 1
            failAfter = limit
        }
        headers.append(("Content-Length", String(body.count)))
        return Plan(status: status, headers: headers, body: isHead ? Data() : body,
                    failAfter: failAfter, bytesPerSecond: o.bytesPerSecond)
    }

    /// RFC 9110 §13.1.5: a range is honored only when the validator matches exactly
    /// (strong ETag comparison or identical Last-Modified date).
    private static func ifRangeMatches(_ ifRange: String?, options: ResourceOptions) -> Bool {
        guard let value = ifRange?.trimmingCharacters(in: .whitespaces), !value.isEmpty else { return true }
        if value.hasPrefix("\"") || value.hasPrefix("W/") {
            guard let etag = options.etag, !etag.hasPrefix("W/"), !value.hasPrefix("W/") else { return false }
            return etag == value
        }
        return options.lastModified == value
    }

    /// Writes the response. Returns false when the connection was deliberately dropped.
    private func write(_ plan: Plan, head: HTTPRequestHead, keepAlive: Bool, on io: AsyncNWConnection) async throws -> Bool {
        var text = "HTTP/1.1 \(plan.status) \(Self.reason(plan.status))\r\n"
        var headers = plan.headers
        if !headers.contains(where: { $0.0 == "Content-Length" }) {
            headers.append(("Content-Length", String(plan.body.count)))
        }
        headers.append(("Connection", keepAlive ? "keep-alive" : "close"))
        for (k, v) in headers { text += "\(k): \(v)\r\n" }
        text += "\r\n"
        try await io.send(Data(text.utf8))
        guard !plan.body.isEmpty else { return true }

        let total = plan.failAfter ?? plan.body.count
        let chunkSize: Int
        if let bps = plan.bytesPerSecond, bps > 0 {
            chunkSize = max(512, min(64 * 1024, bps / 20))
        } else {
            chunkSize = 256 * 1024
        }
        let clock = ContinuousClock()
        let started = clock.now
        var sent = 0
        while sent < total {
            let n = min(chunkSize, total - sent)
            let start = plan.body.startIndex + sent
            try await io.send(plan.body.subdata(in: start..<(start + n)))
            sent += n
            if let bps = plan.bytesPerSecond, bps > 0 {
                let due = started + .milliseconds(Int64(Double(sent) / Double(bps) * 1000))
                if due > clock.now { try await Task.sleep(until: due, clock: clock) }
            }
        }
        if plan.failAfter != nil {
            io.cancel()
            return false
        }
        return true
    }

    static func reason(_ status: Int) -> String {
        switch status {
        case 200: return "OK"
        case 206: return "Partial Content"
        case 301: return "Moved Permanently"
        case 302: return "Found"
        case 303: return "See Other"
        case 307: return "Temporary Redirect"
        case 308: return "Permanent Redirect"
        case 401: return "Unauthorized"
        case 403: return "Forbidden"
        case 404: return "Not Found"
        case 405: return "Method Not Allowed"
        case 416: return "Range Not Satisfiable"
        case 429: return "Too Many Requests"
        case 500: return "Internal Server Error"
        case 503: return "Service Unavailable"
        default: return "Status"
        }
    }
}
