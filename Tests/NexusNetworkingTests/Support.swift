import Foundation
import NexusCore
import NexusTestSupport
@testable import NexusNetworking

/// Builds an `HTTPURLResponse` for validator tests.
func makeResponse(_ status: Int, url: String = "https://example.com/file.bin",
                  headers: [String: String] = [:]) -> HTTPURLResponse {
    HTTPURLResponse(url: URL(string: url)!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
}

/// Starts a loopback server, runs `body`, and stops the server.
func withServer<T>(_ body: (LocalHTTPServer) async throws -> T) async throws -> T {
    let server = LocalHTTPServer()
    try await server.start()
    defer { server.stop() }
    return try await body(server)
}

/// Drains a body stream into memory.
func collect(_ stream: ByteChunkStream) async throws -> Data {
    var data = Data()
    for try await chunk in stream { data.append(chunk) }
    return data
}

/// A client with short timeouts for tests.
func makeTestClient(allowInsecureRedirects: Bool = false, limits: StreamBufferLimits = .default) -> HTTPClient {
    HTTPClient(configuration: HTTPClientConfiguration(requestTimeout: 15, allowInsecureRedirects: allowInsecureRedirects,
                                                      proxy: .direct, bufferLimits: limits))
}
