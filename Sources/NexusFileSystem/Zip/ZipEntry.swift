import Foundation

/// One central-directory entry.
struct ZipEntry: Sendable, Hashable {
    static let encryptedFlag: UInt16 = 1 << 0
    static let strongEncryptionFlag: UInt16 = 1 << 6
    static let utf8Flag: UInt16 = 1 << 11
    static let methodStored: UInt16 = 0
    static let methodDeflate: UInt16 = 8

    var name: String
    var nameHasNUL: Bool
    var versionMadeBy: UInt16
    var flags: UInt16
    var method: UInt16
    var crc32: UInt32
    var compressedSize: UInt64
    var uncompressedSize: UInt64
    var localHeaderOffset: UInt64
    var externalAttributes: UInt32
    /// Offset of the entry's data (after the local header); set by the reader.
    var dataOffset: UInt64 = 0

    /// Host system from "version made by": 3 = Unix, 19 = OS X.
    var hostSystem: UInt8 { UInt8(versionMadeBy >> 8) }

    /// Unix `st_mode` from the external attributes (Unix/OS X hosts only).
    var unixMode: UInt32? {
        guard hostSystem == 3 || hostSystem == 19 else { return nil }
        let mode = externalAttributes >> 16
        return mode == 0 ? nil : mode
    }

    var isEncrypted: Bool { flags & (Self.encryptedFlag | Self.strongEncryptionFlag) != 0 }

    var isDirectory: Bool {
        if name.hasSuffix("/") || name.hasSuffix("\\") { return true }
        if let mode = unixMode { return mode & UInt32(S_IFMT) == UInt32(S_IFDIR) }
        return externalAttributes & 0x10 != 0 && uncompressedSize == 0 // MS-DOS directory attribute
    }

    var isSymlink: Bool {
        guard let mode = unixMode else { return false }
        return mode & UInt32(S_IFMT) == UInt32(S_IFLNK)
    }

    /// True for FIFOs, devices, sockets (never extracted).
    var isSpecialFile: Bool {
        guard let mode = unixMode else { return false }
        let type = mode & UInt32(S_IFMT)
        return type != 0 && type != UInt32(S_IFREG) && type != UInt32(S_IFDIR) && type != UInt32(S_IFLNK)
    }

    /// Only 0644 or 0755 are ever applied.
    var extractedPermissions: mode_t {
        guard let mode = unixMode else { return 0o644 }
        return mode & 0o111 != 0 ? 0o755 : 0o644
    }

    /// Decodes an entry name: UTF-8 when flagged (or valid), otherwise CP437.
    static func decodeName(_ bytes: [UInt8], utf8: Bool) -> String {
        if utf8 || bytes.allSatisfy({ $0 < 0x80 }) {
            return String(decoding: bytes, as: UTF8.self)
        }
        if let s = String(bytes: bytes, encoding: .utf8) { return s }
        let cp437 = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.dosLatinUS.rawValue)))
        return String(bytes: bytes, encoding: cp437) ?? String(decoding: bytes, as: UTF8.self)
    }
}
