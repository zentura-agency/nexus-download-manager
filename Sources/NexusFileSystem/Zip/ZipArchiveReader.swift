import Foundation
import NexusCore

/// Parses the structure of a ZIP archive: end of central directory (EOCD, plus ZIP64 EOCD
/// locator/record), the central directory (with ZIP64 extra fields) and each entry's local
/// header. Entry data ranges are checked to lie inside the archive and not to overlap each other
/// or the central directory (defeats overlapping-entry "zip bombs").
struct ZipArchiveReader {
    static let eocdSignature: UInt32 = 0x0605_4B50
    static let zip64LocatorSignature: UInt32 = 0x0706_4B50
    static let zip64EOCDSignature: UInt32 = 0x0606_4B50
    static let centralSignature: UInt32 = 0x0201_4B50
    static let localSignature: UInt32 = 0x0403_4B50
    static let maxCentralDirectorySize: UInt64 = 512 << 20

    let file: ZipFileHandle
    let maxEntries: Int

    /// Reads and validates all entries.
    func entries() throws -> [ZipEntry] {
        let directory = try locateCentralDirectory()
        guard directory.count <= UInt64(maxEntries) else {
            throw NexusError.unsupported("ZIP archive has \(directory.count) entries (limit \(maxEntries))")
        }
        guard directory.size <= Self.maxCentralDirectorySize,
              directory.offset <= file.size, directory.size <= file.size - directory.offset else {
            throw ZipFormatError.invalid("central directory out of bounds")
        }
        let cd = ZipByteReader(bytes: try file.read(at: directory.offset, count: Int(directory.size)))
        var entries: [ZipEntry] = []
        entries.reserveCapacity(Int(directory.count))
        var p = 0
        while entries.count < Int(directory.count) {
            let (entry, next) = try parseCentralEntry(cd, at: p)
            entries.append(entry)
            p = next
        }
        for i in entries.indices {
            entries[i].dataOffset = try dataOffset(of: entries[i])
        }
        try checkRanges(entries, centralDirectoryOffset: directory.offset)
        return entries
    }

    // MARK: EOCD

    private func locateCentralDirectory() throws -> (offset: UInt64, size: UInt64, count: UInt64) {
        guard file.size >= 22 else { throw ZipFormatError.invalid("file too small") }
        let tailLength = Int(min(file.size, 22 + 0xFFFF))
        let tailStart = file.size - UInt64(tailLength)
        let tail = ZipByteReader(bytes: try file.read(at: tailStart, count: tailLength))
        var found: Int?
        var i = tailLength - 22
        while i >= 0 {
            if tail.bytes[i] == 0x50, tail.bytes[i + 1] == 0x4B, tail.bytes[i + 2] == 0x05, tail.bytes[i + 3] == 0x06 {
                let commentLength = Int(try tail.u16(i + 20))
                if i + 22 + commentLength <= tailLength { found = i; break }
            }
            i -= 1
        }
        guard let e = found else { throw ZipFormatError.invalid("end of central directory not found") }
        let disk = try tail.u16(e + 4)
        let cdDisk = try tail.u16(e + 6)
        var count = UInt64(try tail.u16(e + 10))
        var size = UInt64(try tail.u32(e + 12))
        var offset = UInt64(try tail.u32(e + 16))
        let eocdOffset = tailStart + UInt64(e)

        // ZIP64: the locator sits immediately before the EOCD.
        if eocdOffset >= 20 {
            let locator = ZipByteReader(bytes: try file.read(at: eocdOffset - 20, count: 20))
            if try locator.u32(0) == Self.zip64LocatorSignature {
                let recordOffset = try locator.u64(8)
                guard recordOffset <= file.size, file.size - recordOffset >= 56 else {
                    throw ZipFormatError.invalid("bad ZIP64 locator")
                }
                let record = ZipByteReader(bytes: try file.read(at: recordOffset, count: 56))
                guard try record.u32(0) == Self.zip64EOCDSignature else {
                    throw ZipFormatError.invalid("bad ZIP64 end of central directory")
                }
                guard try record.u32(16) == 0, try record.u32(20) == 0 else {
                    throw NexusError.unsupported("multi-disk ZIP archives")
                }
                count = try record.u64(32)
                size = try record.u64(40)
                offset = try record.u64(48)
                return (offset, size, count)
            }
        }
        guard disk == 0, cdDisk == 0 else { throw NexusError.unsupported("multi-disk ZIP archives") }
        return (offset, size, count)
    }

    // MARK: Central directory

    private func parseCentralEntry(_ cd: ZipByteReader, at p: Int) throws -> (ZipEntry, Int) {
        guard try cd.u32(p) == Self.centralSignature else { throw ZipFormatError.invalid("bad central directory entry") }
        let versionMadeBy = try cd.u16(p + 4)
        let flags = try cd.u16(p + 8)
        let method = try cd.u16(p + 10)
        let crc = try cd.u32(p + 16)
        var compressed = UInt64(try cd.u32(p + 20))
        var uncompressed = UInt64(try cd.u32(p + 24))
        let nameLength = Int(try cd.u16(p + 28))
        let extraLength = Int(try cd.u16(p + 30))
        let commentLength = Int(try cd.u16(p + 32))
        let diskStart = try cd.u16(p + 34)
        let external = try cd.u32(p + 38)
        var localOffset = UInt64(try cd.u32(p + 42))
        let nameBytes = try cd.slice(p + 46, nameLength)
        let extra = ZipByteReader(bytes: try cd.slice(p + 46 + nameLength, extraLength))

        // ZIP64 extended information extra field (0x0001).
        var e = 0
        while e + 4 <= extra.bytes.count {
            let id = try extra.u16(e)
            let len = Int(try extra.u16(e + 2))
            let body = e + 4
            guard body + len <= extra.bytes.count else { throw ZipFormatError.invalid("bad extra field") }
            if id == 0x0001 {
                var q = body
                if uncompressed == 0xFFFF_FFFF { uncompressed = try extra.u64(q); q += 8 }
                if compressed == 0xFFFF_FFFF { compressed = try extra.u64(q); q += 8 }
                if localOffset == 0xFFFF_FFFF { localOffset = try extra.u64(q); q += 8 }
                guard q <= body + len else { throw ZipFormatError.invalid("bad ZIP64 extra field") }
            }
            e = body + len
        }
        guard diskStart == 0 || diskStart == 0xFFFF else { throw NexusError.unsupported("multi-disk ZIP archives") }

        let entry = ZipEntry(
            name: ZipEntry.decodeName(nameBytes, utf8: flags & ZipEntry.utf8Flag != 0),
            nameHasNUL: nameBytes.contains(0),
            versionMadeBy: versionMadeBy, flags: flags, method: method, crc32: crc,
            compressedSize: compressed, uncompressedSize: uncompressed,
            localHeaderOffset: localOffset, externalAttributes: external)
        return (entry, p + 46 + nameLength + extraLength + commentLength)
    }

    // MARK: Local headers

    private func dataOffset(of entry: ZipEntry) throws -> UInt64 {
        let headerOffset = entry.localHeaderOffset
        guard headerOffset <= file.size, file.size - headerOffset >= 30 else {
            throw ZipFormatError.invalid("local header out of bounds")
        }
        let header = ZipByteReader(bytes: try file.read(at: headerOffset, count: 30))
        guard try header.u32(0) == Self.localSignature else { throw ZipFormatError.invalid("bad local header") }
        let localFlags = try header.u16(6)
        if localFlags & (ZipEntry.encryptedFlag | ZipEntry.strongEncryptionFlag) != 0 {
            throw NexusError.unsupported("encrypted ZIP entries are not supported")
        }
        guard try header.u16(8) == entry.method else { throw ZipFormatError.invalid("local/central method mismatch") }
        let nameLength = UInt64(try header.u16(26))
        let extraLength = UInt64(try header.u16(28))
        let start = headerOffset + 30 + nameLength + extraLength
        guard start <= file.size, entry.compressedSize <= file.size - start else {
            throw ZipFormatError.invalid("entry data out of bounds")
        }
        return start
    }

    /// Entry data must not overlap other entries or the central directory.
    private func checkRanges(_ entries: [ZipEntry], centralDirectoryOffset: UInt64) throws {
        let sorted = entries.sorted { $0.localHeaderOffset < $1.localHeaderOffset }
        for (i, entry) in sorted.enumerated() {
            let end = entry.dataOffset + entry.compressedSize
            let limit = i + 1 < sorted.count ? sorted[i + 1].localHeaderOffset : centralDirectoryOffset
            guard end <= limit else { throw ZipFormatError.invalid("overlapping entries") }
        }
    }
}
