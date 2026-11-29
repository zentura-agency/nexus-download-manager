import Compression
import Foundation
@testable import NexusFileSystem

/// Short-lived temp directory under /tmp (symlinks resolved), removed by `cleanup()`.
struct TempDir {
    let url: URL

    init() throws {
        let token = UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(8).lowercased()
        let u = URL(fileURLWithPath: "/tmp/nxfs-\(token)", isDirectory: true)
        try FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        url = u.resolvingSymlinksInPath()
    }

    func path(_ component: String) -> URL { url.appendingPathComponent(component) }

    func write(_ component: String, _ data: Data) throws -> URL {
        let u = path(component)
        try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: u)
        return u
    }

    func cleanup() { try? FileManager.default.removeItem(at: url) }
}

/// Deterministic pseudo-random bytes (xorshift64*).
func randomBytes(_ count: Int, seed: UInt64 = 42) -> Data {
    var state = seed | 1
    var out = Data(count: count)
    out.withUnsafeMutableBytes { (raw: UnsafeMutableRawBufferPointer) in   // typed: Swift 6.3 finds two overloads
        for i in 0..<count {
            state ^= state >> 12
            state ^= state << 25
            state ^= state >> 27
            raw[i] = UInt8(truncatingIfNeeded: (state &* 0x2545_F491_4F6C_DD1D) >> 56)
        }
    }
    return out
}

/// Raw DEFLATE (RFC 1951) via Apple Compression.
func rawDeflate(_ data: Data) -> Data {
    let capacity = data.count + data.count / 10 + 1024
    var out = Data(count: capacity)
    let n = out.withUnsafeMutableBytes { dst in
        data.withUnsafeBytes { src in
            compression_encode_buffer(dst.bindMemory(to: UInt8.self).baseAddress!, capacity,
                                      src.bindMemory(to: UInt8.self).baseAddress!, data.count, nil, COMPRESSION_ZLIB)
        }
    }
    return out.prefix(n)
}

/// Builds ZIP archives byte by byte (to craft malicious or unusual archives).
struct ZipBuilder {
    struct Entry {
        var name: String
        var data: Data
        var method: UInt16 = 8
        var flags: UInt16 = 0
        var versionMadeBy: UInt16 = (3 << 8) | 20 // Unix
        var unixMode: UInt32 = 0o100644
        var crcOverride: UInt32?
        var uncompressedSizeOverride: UInt64?
        var nameBytesOverride: [UInt8]?
    }

    var entries: [Entry] = []
    var zip64 = false

    mutating func add(_ e: Entry) { entries.append(e) }

    func build() -> Data {
        var out = Data()
        var central = Data()
        for e in entries {
            let nameBytes = e.nameBytesOverride ?? Array(e.name.utf8)
            let payload = e.method == 8 ? rawDeflate(e.data) : e.data
            let crc = e.crcOverride ?? CRC32.checksum(e.data)
            let usize = e.uncompressedSizeOverride ?? UInt64(e.data.count)
            let csize = UInt64(payload.count)
            let offset = UInt64(out.count)

            var local = Data()
            local.u32(0x0403_4B50); local.u16(zip64 ? 45 : 20); local.u16(e.flags); local.u16(e.method)
            local.u16(0); local.u16(0x21); local.u32(crc)
            local.u32(zip64 ? 0xFFFF_FFFF : UInt32(csize)); local.u32(zip64 ? 0xFFFF_FFFF : UInt32(usize))
            local.u16(UInt16(nameBytes.count))
            local.u16(zip64 ? 20 : 0)
            local.append(contentsOf: nameBytes)
            if zip64 { local.u16(0x0001); local.u16(16); local.u64(usize); local.u64(csize) }
            out.append(local)
            out.append(payload)

            var c = Data()
            c.u32(0x0201_4B50); c.u16(e.versionMadeBy); c.u16(zip64 ? 45 : 20); c.u16(e.flags); c.u16(e.method)
            c.u16(0); c.u16(0x21); c.u32(crc)
            c.u32(zip64 ? 0xFFFF_FFFF : UInt32(csize)); c.u32(zip64 ? 0xFFFF_FFFF : UInt32(usize))
            c.u16(UInt16(nameBytes.count)); c.u16(zip64 ? 28 : 0); c.u16(0); c.u16(0); c.u16(0)
            c.u32(e.unixMode << 16)
            c.u32(zip64 ? 0xFFFF_FFFF : UInt32(offset))
            c.append(contentsOf: nameBytes)
            if zip64 { c.u16(0x0001); c.u16(24); c.u64(usize); c.u64(csize); c.u64(offset) }
            central.append(c)
        }
        let cdOffset = UInt64(out.count)
        out.append(central)
        if zip64 {
            let recordOffset = UInt64(out.count)
            var r = Data()
            r.u32(0x0606_4B50); r.u64(44); r.u16(45); r.u16(45); r.u32(0); r.u32(0)
            r.u64(UInt64(entries.count)); r.u64(UInt64(entries.count)); r.u64(UInt64(central.count)); r.u64(cdOffset)
            out.append(r)
            var l = Data()
            l.u32(0x0706_4B50); l.u32(0); l.u64(recordOffset); l.u32(1)
            out.append(l)
        }
        var eocd = Data()
        eocd.u32(0x0605_4B50); eocd.u16(0); eocd.u16(0)
        eocd.u16(zip64 ? 0xFFFF : UInt16(entries.count)); eocd.u16(zip64 ? 0xFFFF : UInt16(entries.count))
        eocd.u32(zip64 ? 0xFFFF_FFFF : UInt32(central.count)); eocd.u32(zip64 ? 0xFFFF_FFFF : UInt32(cdOffset))
        eocd.u16(0)
        out.append(eocd)
        return out
    }
}

extension Data {
    mutating func u16(_ v: UInt16) { Swift.withUnsafeBytes(of: v.littleEndian) { append(contentsOf: $0) } }
    mutating func u32(_ v: UInt32) { Swift.withUnsafeBytes(of: v.littleEndian) { append(contentsOf: $0) } }
    mutating func u64(_ v: UInt64) { Swift.withUnsafeBytes(of: v.littleEndian) { append(contentsOf: $0) } }
}

/// Runs a command line tool synchronously; returns its exit status.
@discardableResult
func run(_ tool: String, _ args: [String], cwd: URL) throws -> Int32 {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: tool)
    p.arguments = args
    p.currentDirectoryURL = cwd
    p.standardOutput = FileHandle.nullDevice
    p.standardError = FileHandle.nullDevice
    try p.run()
    p.waitUntilExit()
    return p.terminationStatus
}

func posixPermissions(_ url: URL) throws -> Int {
    (try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber)?.intValue ?? -1
}
