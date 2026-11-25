import Compression
import CryptoKit
import Darwin
import Foundation
import NexusCore
import Security

/// Integrity checks for downloaded site tools. Nothing here runs the downloaded programs.
public enum ToolVerifier {
    // MARK: Hashes

    /// Lowercase hex SHA-256 of a file (streaming).
    public static func sha256(of url: URL) throws -> String {
        guard let handle = try? FileHandle(forReadingFrom: url) else {
            throw NexusError.fileSystem("Cannot read \(url.lastPathComponent)")
        }
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let chunk = try handle.read(upToCount: 1 << 20) ?? Data()
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static func isHexDigest(_ s: String) -> Bool {
        s.utf8.count == 64 && s.allSatisfy { $0.isHexDigit }
    }

    /// `sha256:<hex>` from the GitHub API `digest` field.
    public static func digestFromAPI(_ digest: String?) -> String? {
        guard let digest, digest.lowercased().hasPrefix("sha256:") else { return nil }
        let hex = String(digest.dropFirst(7)).lowercased()
        return isHexDigest(hex) ? hex : nil
    }

    /// The hash for `fileName` in a `SHA2-256SUMS` file (`<hex>  name` or `<hex> *name`).
    public static func digestFromSums(_ text: String, fileName: String) -> String? {
        for line in text.split(whereSeparator: \.isNewline) {
            let parts = line.split(maxSplits: 1, whereSeparator: { $0 == " " || $0 == "\t" })
            guard parts.count == 2 else { continue }
            var name = parts[1].trimmingCharacters(in: .whitespaces)
            if name.hasPrefix("*") { name.removeFirst() }
            if name.hasPrefix("./") { name.removeFirst(2) }
            let hex = parts[0].lowercased()
            if name == fileName, isHexDigest(hex) { return hex }
        }
        return nil
    }

    /// The first 64-hex token of a one-hash file (`.sha256`, `.sha256sum`).
    public static func digestFromChecksumFile(_ text: String) -> String? {
        for token in text.split(whereSeparator: { $0.isWhitespace }) {
            let hex = token.lowercased()
            if isHexDigest(hex) { return hex }
        }
        return nil
    }

    // MARK: Architecture

    /// True when the Mach-O (thin or universal) at `url` contains an arm64 slice.
    public static func containsARM64(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url),
              let head = try? handle.read(upToCount: 4096) else { return false }
        try? handle.close()
        return containsARM64(header: [UInt8](head))
    }

    static func containsARM64(header b: [UInt8]) -> Bool {
        let cpuARM64: UInt32 = 0x0100_000C
        func le(_ o: Int) -> UInt32? {
            guard o + 4 <= b.count else { return nil }
            return UInt32(b[o]) | UInt32(b[o + 1]) << 8 | UInt32(b[o + 2]) << 16 | UInt32(b[o + 3]) << 24
        }
        func be(_ o: Int) -> UInt32? {
            guard o + 4 <= b.count else { return nil }
            return UInt32(b[o]) << 24 | UInt32(b[o + 1]) << 16 | UInt32(b[o + 2]) << 8 | UInt32(b[o + 3])
        }
        guard let magicLE = le(0), let magicBE = be(0) else { return false }
        if magicLE == 0xFEED_FACF { return le(4) == cpuARM64 }          // thin 64-bit
        if magicBE == 0xCAFE_BABE || magicBE == 0xCAFE_BABF {             // universal
            let entrySize = magicBE == 0xCAFE_BABF ? 32 : 20
            guard let count = be(4), count > 0, count <= 16 else { return false }
            for i in 0..<Int(count) where be(8 + i * entrySize) == cpuARM64 { return true }
        }
        return false
    }

    // MARK: Code signature

    /// Validates the code signature (optionally against a requirement) and returns the Team ID.
    /// This reads the signature only; the program is not run.
    public static func checkCodeSignature(_ url: URL, requirement: String?) throws -> String? {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, SecCSFlags(), &code) == errSecSuccess, let code else {
            throw NexusError.siteMedia(.engineMissing, "\(url.lastPathComponent) has no valid code signature.")
        }
        var compiled: SecRequirement?
        if let requirement {
            guard SecRequirementCreateWithString(requirement as CFString, SecCSFlags(), &compiled) == errSecSuccess else {
                throw NexusError.invalidArgument("code requirement")
            }
        }
        let status = SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSCheckAllArchitectures), compiled)
        guard status == errSecSuccess else {
            throw NexusError.siteMedia(.engineMissing, "\(url.lastPathComponent) failed the code signature check.")
        }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let dict = info as? [String: Any] else { return nil }
        return dict[kSecCodeInfoTeamIdentifier as String] as? String
    }

    // MARK: ZIP listing (before extraction)

    public struct ZipEntryInfo: Sendable, Hashable {
        public var name: String
        public var isDirectory: Bool
        public var isSymlink: Bool
        public var symlinkTarget: String?
        public var uncompressedSize: UInt64
    }

    static let maxEntries = 50_000
    static let maxTotalBytes: UInt64 = 2 << 30

    /// Lists a ZIP's central directory and rejects anything that could write outside the
    /// extraction folder: absolute paths, `..`, backslashes, NUL, symlinks pointing outside, and
    /// entries placed underneath a symlink.
    public static func validatedEntries(ofZip url: URL) throws -> [ZipEntryInfo] {
        let entries = try ZipCentralDirectory.read(url)
        guard entries.count <= maxEntries else { throw unsafe("too many entries") }
        var total: UInt64 = 0
        var symlinks = Set<String>()
        for entry in entries {
            total += entry.uncompressedSize
            guard total <= maxTotalBytes else { throw unsafe("too large") }
            let path = try safeComponents(entry.name)
            if entry.isSymlink {
                guard let target = entry.symlinkTarget, !target.isEmpty, target.utf8.count <= 1024,
                      !target.hasPrefix("/"), !target.contains("\u{0}") else { throw unsafe("bad link") }
                var resolved = Array(path.dropLast())
                for part in target.split(separator: "/", omittingEmptySubsequences: true) {
                    if part == "." { continue }
                    if part == ".." {
                        guard !resolved.isEmpty else { throw unsafe("link escapes the folder") }
                        resolved.removeLast()
                    } else {
                        resolved.append(String(part))
                    }
                }
                symlinks.insert(path.joined(separator: "/"))
            }
        }
        // Nothing may be written through a symlink.
        for entry in entries {
            let path = try safeComponents(entry.name)
            for depth in 1..<max(1, path.count) where symlinks.contains(path.prefix(depth).joined(separator: "/")) {
                throw unsafe("entry inside a link")
            }
        }
        return entries
    }

    static func safeComponents(_ name: String) throws -> [String] {
        guard !name.isEmpty, name.utf8.count <= 1024, !name.hasPrefix("/"), !name.contains("\\"),
              !name.contains("\u{0}") else { throw unsafe("bad path") }
        let parts = name.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        guard !parts.isEmpty, !parts.contains(".."), !parts.contains(".") else { throw unsafe("bad path") }
        return parts
    }

    static func unsafe(_ why: String) -> NexusError {
        .pathTraversal("unsafe tool archive (\(why))")
    }

    /// After extraction: every symlink must resolve inside `root`, nothing may be group/world
    /// writable, and no quarantine attribute is kept.
    static func checkExtractedTree(_ root: URL) throws {
        let fm = FileManager.default
        guard let walker = fm.enumerator(at: root, includingPropertiesForKeys: [.isSymbolicLinkKey],
                                         options: [], errorHandler: { _, _ in false }) else {
            throw NexusError.fileSystem("Cannot inspect the extracted tool")
        }
        for case let url as URL in walker {
            var st = stat()
            guard lstat(url.path, &st) == 0 else { throw NexusError.fileSystem("Cannot inspect the extracted tool") }
            if (st.st_mode & S_IFMT) == S_IFLNK {
                guard SiteFiles.isInside(url.path, directory: root.path) else { throw unsafe("link escapes the folder") }
            } else {
                if st.st_mode & 0o022 != 0 { _ = chmod(url.path, st.st_mode & 0o7755) }
                removexattr(url.path, "com.apple.quarantine", XATTR_NOFOLLOW)
            }
        }
        removexattr(root.path, "com.apple.quarantine", XATTR_NOFOLLOW)
    }
}

/// Minimal ZIP central directory reader (ZIP64 aware) used only to vet archives before `ditto`.
enum ZipCentralDirectory {
    static func read(_ url: URL) throws -> [ToolVerifier.ZipEntryInfo] {
        guard let handle = try? FileHandle(forReadingFrom: url) else { throw ToolVerifier.unsafe("unreadable") }
        defer { try? handle.close() }
        let size = try handle.seekToEnd()
        guard size >= 22 else { throw ToolVerifier.unsafe("not a zip") }
        let tailLength = min(size, 65_557)
        try handle.seek(toOffset: size - tailLength)
        let tail = [UInt8](try handle.read(upToCount: Int(tailLength)) ?? Data())
        guard let eocd = (0...(tail.count - 22)).reversed().first(where: { u32(tail, $0) == 0x0605_4B50 }) else {
            throw ToolVerifier.unsafe("not a zip")
        }
        var count = UInt64(u16(tail, eocd + 10))
        var cdSize = UInt64(u32(tail, eocd + 12))
        var cdOffset = UInt64(u32(tail, eocd + 16))
        if count == 0xFFFF || cdSize == 0xFFFF_FFFF || cdOffset == 0xFFFF_FFFF {
            guard eocd >= 20, u32(tail, eocd - 20) == 0x0706_4B50 else { throw ToolVerifier.unsafe("bad zip64") }
            let recordOffset = u64(tail, eocd - 20 + 8)
            try handle.seek(toOffset: recordOffset)
            let record = [UInt8](try handle.read(upToCount: 56) ?? Data())
            guard record.count == 56, u32(record, 0) == 0x0606_4B50 else { throw ToolVerifier.unsafe("bad zip64") }
            count = u64(record, 32)
            cdSize = u64(record, 40)
            cdOffset = u64(record, 48)
        }
        guard count <= UInt64(ToolVerifier.maxEntries), cdSize <= 64 << 20, cdOffset + cdSize <= size else {
            throw ToolVerifier.unsafe("bad directory")
        }
        try handle.seek(toOffset: cdOffset)
        let cd = [UInt8](try handle.read(upToCount: Int(cdSize)) ?? Data())
        guard cd.count == Int(cdSize) else { throw ToolVerifier.unsafe("bad directory") }
        var entries: [ToolVerifier.ZipEntryInfo] = []
        var p = 0
        for _ in 0..<count {
            guard p + 46 <= cd.count, u32(cd, p) == 0x0201_4B50 else { throw ToolVerifier.unsafe("bad entry") }
            let madeBy = u16(cd, p + 4)
            let method = u16(cd, p + 10)
            var compressed = UInt64(u32(cd, p + 20))
            var uncompressed = UInt64(u32(cd, p + 24))
            let nameLength = Int(u16(cd, p + 28))
            let extraLength = Int(u16(cd, p + 30))
            let commentLength = Int(u16(cd, p + 32))
            let external = u32(cd, p + 38)
            var localOffset = UInt64(u32(cd, p + 42))
            let end = p + 46 + nameLength + extraLength + commentLength
            guard end <= cd.count else { throw ToolVerifier.unsafe("bad entry") }
            let nameBytes = Array(cd[(p + 46)..<(p + 46 + nameLength)])
            guard let name = String(bytes: nameBytes, encoding: .utf8) else { throw ToolVerifier.unsafe("bad name") }
            // ZIP64 extra field (id 1): sizes and offset when the 32-bit fields are saturated.
            var e = p + 46 + nameLength
            let extraEnd = e + extraLength
            while e + 4 <= extraEnd {
                let id = u16(cd, e)
                let len = Int(u16(cd, e + 2))
                var q = e + 4
                if id == 0x0001 {
                    if uncompressed == 0xFFFF_FFFF, q + 8 <= e + 4 + len { uncompressed = u64(cd, q); q += 8 }
                    if compressed == 0xFFFF_FFFF, q + 8 <= e + 4 + len { compressed = u64(cd, q); q += 8 }
                    if localOffset == 0xFFFF_FFFF, q + 8 <= e + 4 + len { localOffset = u64(cd, q) }
                }
                e += 4 + len
            }
            let unixMode = madeBy >> 8 == 3 ? (external >> 16) & 0xFFFF : 0
            let isLink = unixMode & 0o170000 == 0o120000
            var target: String?
            if isLink {
                target = try readLinkTarget(handle, localOffset: localOffset, compressed: compressed,
                                            uncompressed: uncompressed, method: method, archiveSize: size)
            }
            entries.append(.init(name: name, isDirectory: name.hasSuffix("/"), isSymlink: isLink,
                                 symlinkTarget: target, uncompressedSize: uncompressed))
            p = end
        }
        return entries
    }

    private static func readLinkTarget(_ handle: FileHandle, localOffset: UInt64, compressed: UInt64,
                                       uncompressed: UInt64, method: UInt16, archiveSize: UInt64) throws -> String {
        guard compressed <= 4096, uncompressed <= 4096, localOffset + 30 <= archiveSize else {
            throw ToolVerifier.unsafe("bad link")
        }
        try handle.seek(toOffset: localOffset)
        let header = [UInt8](try handle.read(upToCount: 30) ?? Data())
        guard header.count == 30, u32(header, 0) == 0x0403_4B50 else { throw ToolVerifier.unsafe("bad link") }
        let dataOffset = localOffset + 30 + UInt64(u16(header, 26)) + UInt64(u16(header, 28))
        try handle.seek(toOffset: dataOffset)
        let raw = [UInt8](try handle.read(upToCount: Int(compressed)) ?? Data())
        guard raw.count == Int(compressed) else { throw ToolVerifier.unsafe("bad link") }
        let bytes: [UInt8]
        switch method {
        case 0: bytes = raw
        case 8:
            var output = [UInt8](repeating: 0, count: 4097)
            let n = raw.withUnsafeBufferPointer { src in
                compression_decode_buffer(&output, output.count, src.baseAddress!, src.count, nil, COMPRESSION_ZLIB)
            }
            guard n > 0, n <= 4096 else { throw ToolVerifier.unsafe("bad link") }
            bytes = Array(output.prefix(n))
        default: throw ToolVerifier.unsafe("bad link")
        }
        guard let target = String(bytes: bytes, encoding: .utf8) else { throw ToolVerifier.unsafe("bad link") }
        return target
    }

    static func u16(_ b: [UInt8], _ o: Int) -> UInt16 {
        guard o + 2 <= b.count else { return 0 }
        return UInt16(b[o]) | UInt16(b[o + 1]) << 8
    }

    static func u32(_ b: [UInt8], _ o: Int) -> UInt32 {
        guard o + 4 <= b.count else { return 0 }
        return UInt32(b[o]) | UInt32(b[o + 1]) << 8 | UInt32(b[o + 2]) << 16 | UInt32(b[o + 3]) << 24
    }

    static func u64(_ b: [UInt8], _ o: Int) -> UInt64 {
        UInt64(u32(b, o)) | UInt64(u32(b, o + 4)) << 32
    }
}
