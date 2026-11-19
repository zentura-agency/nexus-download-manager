import Foundation
import NexusCore
import Testing
@testable import NexusTorrent

/// Minimal bencode encoder for hand-built (malicious) torrents.
enum Bencode {
    indirect enum Value {
        case int(Int64)
        case str(Data)
        case list([Value])
        case dict([(String, Value)])

        static func s(_ string: String) -> Value { .str(Data(string.utf8)) }
    }

    static func encode(_ v: Value) -> Data {
        switch v {
        case .int(let i): return Data("i\(i)e".utf8)
        case .str(let d): return Data("\(d.count):".utf8) + d
        case .list(let l): return Data("l".utf8) + l.reduce(Data()) { $0 + encode($1) } + Data("e".utf8)
        case .dict(let entries):
            var out = Data("d".utf8)
            for (k, v) in entries.sorted(by: { $0.0 < $1.0 }) { out += encode(.s(k)) + encode(v) }
            return out + Data("e".utf8)
        }
    }
}

@Suite("TorrentParser")
struct TorrentParserTests {
    struct Layout: Sendable, CustomStringConvertible {
        var mode: TorrentCreator.Mode
        var multiFile: Bool
        var isPrivate: Bool
        var description: String { "\(mode) multi=\(multiFile) private=\(isPrivate)" }
    }

    static let layouts: [Layout] = [
        Layout(mode: .v1Only, multiFile: false, isPrivate: false),
        Layout(mode: .v1Only, multiFile: true, isPrivate: true),
        Layout(mode: .v2Only, multiFile: false, isPrivate: false),
        Layout(mode: .v2Only, multiFile: true, isPrivate: false),
        Layout(mode: .hybrid, multiFile: false, isPrivate: true),
        Layout(mode: .hybrid, multiFile: true, isPrivate: false),
    ]

    @Test("matches libtorrent for torrents created by nx_create_torrent", arguments: layouts)
    func matchesLibtorrent(_ layout: Layout) async throws {
        let dir = try TestEnv.makeTempDir()
        defer { TestEnv.remove(dir) }
        let source: URL
        if layout.multiFile {
            source = dir.appendingPathComponent("bundle", isDirectory: true)
            try TestEnv.writeRandomFile(source.appendingPathComponent("a.bin"), size: 70_000)
            try TestEnv.writeRandomFile(source.appendingPathComponent("sub/b.bin"), size: 33_333)
            try TestEnv.writeRandomFile(source.appendingPathComponent("sub/c.txt"), size: 16_384)
        } else {
            source = dir.appendingPathComponent("single.bin")
            try TestEnv.writeRandomFile(source, size: 100_001)
        }
        let options = TorrentCreator.Options(pieceSize: 16_384, isPrivate: layout.isPrivate, mode: layout.mode,
                                             trackers: [["http://127.0.0.1:1/announce"], ["udp://127.0.0.1:2/announce"]],
                                             webSeeds: ["https://seed.example.org/"], comment: "unit test")
        let data = try await TorrentCreator.create(source: source, options: options)
        let ours = try TorrentParser.parse(data)
        let lt = try TorrentCreator.libtorrentMetadata(for: data)

        #expect(ours.infoHashV1 == lt.infoHashV1)
        #expect(ours.infoHashV2 == lt.infoHashV2)
        switch layout.mode {
        case .v1Only: #expect(ours.infoHashV1 != nil && ours.infoHashV2 == nil && ours.protocolVersion == .v1)
        case .v2Only: #expect(ours.infoHashV1 == nil && ours.infoHashV2 != nil && ours.protocolVersion == .v2)
        case .hybrid: #expect(ours.infoHashV1 != nil && ours.infoHashV2 != nil && ours.protocolVersion == .hybrid)
        }
        #expect(ours.protocolVersion == lt.protocolVersion)
        #expect(ours.name == lt.name)
        #expect(ours.pieceLength == lt.pieceLength)
        #expect(ours.pieceCount == lt.pieceCount)
        #expect(ours.totalSize == lt.totalSize)
        #expect(ours.isPrivate == layout.isPrivate)
        #expect(lt.isPrivate == layout.isPrivate)
        #expect(ours.files.map(\.path) == lt.files.map(\.path), "ours \(ours.files.map { "\($0.path):\($0.size):\($0.isPadFile)" }) lt \(lt.files.map { "\($0.path):\($0.size):\($0.isPadFile)" })")
        #expect(ours.files.map(\.size) == lt.files.map(\.size))
        #expect(ours.files.map(\.isPadFile) == lt.files.map(\.isPadFile))
        #expect(ours.trackers == [["http://127.0.0.1:1/announce"], ["udp://127.0.0.1:2/announce"]])
        #expect(ours.webSeeds == ["https://seed.example.org/"])
        #expect(ours.comment == "unit test")
        #expect(ours.createdBy == "Nexus/1.0")
        #expect(ours.creationDate != nil)
    }

    // MARK: - Malicious input

    private func info(files: Bencode.Value? = nil, length: Int64? = 16_384, pieceLength: Int64 = 16_384,
                      pieces: Int = 1, name: String = "evil") -> Bencode.Value {
        var entries: [(String, Bencode.Value)] = [
            ("name", .s(name)), ("piece length", .int(pieceLength)),
            ("pieces", .str(Data(repeating: 0xab, count: 20 * pieces))),
        ]
        if let files { entries.append(("files", files)) } else if let length { entries.append(("length", .int(length))) }
        return .dict(entries)
    }

    private func torrent(_ info: Bencode.Value) -> Data {
        Bencode.encode(.dict([("announce", .s("http://127.0.0.1:1/announce")), ("info", info)]))
    }

    @Test("hand-built ../../etc/passwd path is rejected")
    func traversal() async throws {
        let files: Bencode.Value = .list([
            .dict([("length", .int(16_384)), ("path", .list([.s(".."), .s(".."), .s("etc"), .s("passwd")]))]),
        ])
        let data = torrent(info(files: files, length: nil))
        #expect(throws: NexusError.self) { try TorrentParser.parse(data) }
        do {
            _ = try TorrentParser.parse(data)
        } catch let error as NexusError {
            guard case .pathTraversal = error else {
                Issue.record("expected pathTraversal, got \(error)")
                return
            }
        }
        // Slash smuggled inside one component, absolute path, traversal in the name.
        let slash: Bencode.Value = .list([.dict([("length", .int(16_384)), ("path", .list([.s("../x")]))])])
        #expect(throws: NexusError.self) { try TorrentParser.parse(torrent(info(files: slash, length: nil))) }
        let absolute: Bencode.Value = .list([.dict([("length", .int(16_384)), ("path", .list([.s("/etc/passwd")]))])])
        #expect(throws: NexusError.self) { try TorrentParser.parse(torrent(info(files: absolute, length: nil))) }
        #expect(throws: NexusError.self) { try TorrentParser.parse(torrent(info(name: ".."))) }
    }

    @Test("TorrentManager refuses an unsafe torrent before libtorrent sees it")
    func engineRejectsTraversal() async throws {
        let node = try await TestEnv.makeNode()
        let files: Bencode.Value = .list([
            .dict([("length", .int(16_384)), ("path", .list([.s(".."), .s(".."), .s("etc"), .s("passwd")]))]),
        ])
        await #expect(throws: NexusError.self) {
            _ = try await node.manager.add(AddTorrentRequest(source: .torrentFile(torrent(info(files: files, length: nil)))))
        }
        #expect(await node.manager.allTorrents().isEmpty)
        await TestEnv.cleanup([node])
    }

    @Test("deep nesting is rejected")
    func deepNesting() {
        let depth = 200
        let nested = Data(repeating: UInt8(ascii: "l"), count: depth) + Data(repeating: UInt8(ascii: "e"), count: depth)
        let data = Data("d4:info".utf8) + nested + Data("e".utf8)
        #expect(throws: NexusError.self) { try TorrentParser.parse(data) }
        #expect(throws: NexusError.self) { try BencodeDecoder().decode(nested) }
        // 60 levels is within limits.
        let ok = Data(repeating: UInt8(ascii: "l"), count: 60) + Data(repeating: UInt8(ascii: "e"), count: 60)
        #expect(throws: Never.self) { try BencodeDecoder().decode(ok) }
    }

    @Test("huge or malformed length prefixes are rejected")
    func hugeLength() {
        #expect(throws: NexusError.self) { try TorrentParser.parse(Data("d4:info99999999999999999999:xe".utf8)) }
        #expect(throws: NexusError.self) { try TorrentParser.parse(Data("d4:info2147483647:xe".utf8)) }
        #expect(throws: NexusError.self) { try BencodeDecoder().decode(Data("i01e".utf8)) }
        #expect(throws: NexusError.self) { try BencodeDecoder().decode(Data("i-0e".utf8)) }
        #expect(throws: NexusError.self) { try BencodeDecoder().decode(Data("i99999999999999999999e".utf8)) }
        #expect(throws: NexusError.self) { try BencodeDecoder().decode(Data("4:spamextra".utf8)) }
        #expect(throws: NexusError.self) { try BencodeDecoder().decode(Data("di1e4:spame".utf8)) }
        #expect(throws: NexusError.self) { try TorrentParser.parse(Data(count: 11 * 1024 * 1024)) }
    }

    @Test("piece length and pieces size are validated")
    func pieceValidation() {
        #expect(throws: NexusError.self) { try TorrentParser.parse(torrent(info(pieceLength: 20_000))) }
        #expect(throws: NexusError.self) { try TorrentParser.parse(torrent(info(pieceLength: 8_192))) }
        #expect(throws: NexusError.self) { try TorrentParser.parse(torrent(info(length: 40_000, pieces: 1))) }
        var badPieces = info()
        if case .dict(var entries) = badPieces {
            entries.removeAll { $0.0 == "pieces" }
            entries.append(("pieces", .str(Data(count: 19))))
            badPieces = .dict(entries)
        }
        #expect(throws: NexusError.self) { try TorrentParser.parse(torrent(badPieces)) }
        // The well-formed baseline parses.
        #expect(throws: Never.self) { try TorrentParser.parse(torrent(info())) }
    }

    @Test("pad and symlink attributes are flagged")
    func attributes() throws {
        let files: Bencode.Value = .list([
            .dict([("length", .int(10_000)), ("path", .list([.s("a.bin")]))]),
            .dict([("attr", .s("p")), ("length", .int(6_384)), ("path", .list([.s(".pad"), .s("6384")]))]),
            .dict([("attr", .s("l")), ("length", .int(0)), ("path", .list([.s("link")])),
                   ("symlink path", .list([.s("a.bin")]))]),
        ])
        let parsed = try TorrentParser.parseDetailed(torrent(info(files: files, length: nil, pieces: 1)))
        let entries = parsed.metadata.files
        #expect(entries.count == 3)
        #expect(entries[1].isPadFile)
        #expect(entries[1].path == "evil/.pad/6384")
        #expect(entries[2].isSymlink)
        #expect(parsed.symlinkTargets[2] == "a.bin")
        #expect(parsed.metadata.totalSize == 10_000)

        let escaping: Bencode.Value = .list([
            .dict([("length", .int(16_384)), ("path", .list([.s("a.bin")]))]),
            .dict([("attr", .s("l")), ("length", .int(0)), ("path", .list([.s("link")])),
                   ("symlink path", .list([.s(".."), .s("secret")]))]),
        ])
        #expect(throws: NexusError.self) { try TorrentParser.parse(torrent(info(files: escaping, length: nil))) }
    }
}
