import CryptoKit
import Foundation
import NexusCore

/// Pure-Swift, validating .torrent parser (BEP 3 / BEP 47 / BEP 52).
///
/// Used for previews (`inspectTorrent`) and as a gate before any bytes reach libtorrent.
/// It rejects path traversal / absolute paths in every file and symlink path, piece
/// lengths that are not a power of two ≥ 16 KiB, and inconsistent `pieces` lengths.
/// File indices match libtorrent's (pad files included, implicit v2 pad files emulated).
public enum TorrentParser {
    public static let maxTorrentBytes = 10 * 1024 * 1024
    public static let minPieceLength = 16 * 1024

    /// Result of parsing; `metadata` mirrors ``TorrentMetadataInfo`` and `infoRange`
    /// locates the raw info dictionary in the input.
    public struct Parsed: Sendable, Hashable {
        public var metadata: TorrentMetadataInfo
        public var infoRange: Range<Int>
        /// Symlink targets by file index (relative, validated).
        public var symlinkTargets: [Int: String]
    }

    /// Parses and validates `.torrent` bytes.
    public static func parse(_ data: Data) throws -> TorrentMetadataInfo {
        try parseDetailed(data).metadata
    }

    public static func parseDetailed(_ data: Data) throws -> Parsed {
        guard data.count <= maxTorrentBytes else { throw NexusError.invalidTorrent("file larger than 10 MiB") }
        let root = try BencodeDecoder(limits: .init(maxInputBytes: maxTorrentBytes)).decode(data)
        guard root.dictionary != nil else { throw NexusError.invalidTorrent("root is not a dictionary") }
        guard let info = root["info"], info.dictionary != nil else {
            throw NexusError.invalidTorrent("missing info dictionary")
        }
        let infoBytes = data.subdata(in: (data.startIndex + info.range.lowerBound)..<(data.startIndex + info.range.upperBound))

        guard let pieceLengthValue = info["piece length"]?.integer else {
            throw NexusError.invalidTorrent("missing piece length")
        }
        guard pieceLengthValue >= Int64(minPieceLength), pieceLengthValue <= Int64(Int32.max),
              pieceLengthValue & (pieceLengthValue - 1) == 0 else {
            throw NexusError.invalidTorrent("piece length \(pieceLengthValue) is not a power of two ≥ 16 KiB")
        }
        let pieceLength = Int(pieceLengthValue)

        let rawName = info["name.utf-8"]?.string ?? info["name"]?.string
        guard let nameString = rawName, !nameString.isEmpty else { throw NexusError.invalidTorrent("missing name") }
        let nameComponents = try PathSafety.validatedComponents(of: nameString)
        guard nameComponents.count == 1, let name = nameComponents.first else {
            throw NexusError.pathTraversal(nameString)
        }

        let hasV1 = info["pieces"] != nil
        let metaVersion = info["meta version"]?.integer
        let hasV2 = metaVersion == 2 && info["file tree"] != nil
        if metaVersion != nil, metaVersion != 2 { throw NexusError.invalidTorrent("unsupported meta version") }
        guard hasV1 || hasV2 else { throw NexusError.invalidTorrent("neither v1 pieces nor v2 file tree present") }

        var files: [TorrentFileEntry] = []
        var symlinks: [Int: String] = [:]
        var pieceCount = 0

        if hasV1 {
            (files, symlinks) = try parseV1Files(info: info, name: name)
            guard let pieces = info["pieces"]?.bytes, pieces.count % 20 == 0 else {
                throw NexusError.invalidTorrent("pieces length is not a multiple of 20")
            }
            let total = files.reduce(Int64(0)) { $0 + $1.size }
            let expected = total == 0 ? 0 : Int((total + Int64(pieceLength) - 1) / Int64(pieceLength))
            guard pieces.count / 20 == expected else {
                throw NexusError.invalidTorrent("pieces length does not match total size")
            }
            pieceCount = expected
        }
        if hasV2 {
            let (v2Files, v2Symlinks, v2Pieces) = try parseV2Files(info: info, name: name, pieceLength: pieceLength)
            if hasV1 {
                let v1Real = files.filter { !$0.isPadFile }.map { $0.path }
                let v2Real = v2Files.filter { !$0.isPadFile }.map { $0.path }
                guard v1Real == v2Real else { throw NexusError.invalidTorrent("hybrid torrent v1/v2 file lists differ") }
            } else {
                files = v2Files
                symlinks = v2Symlinks
                pieceCount = v2Pieces
            }
        }

        let realSize = files.filter { !$0.isPadFile }.reduce(Int64(0)) { $0 + $1.size }
        let v1Hash = hasV1 ? Insecure.SHA1.hash(data: infoBytes).hexString : nil
        let v2Hash = hasV2 ? SHA256.hash(data: infoBytes).hexString : nil
        let version: TorrentProtocolVersion = hasV1 && hasV2 ? .hybrid : (hasV2 ? .v2 : .v1)

        let metadata = TorrentMetadataInfo(
            name: name,
            infoHashV1: v1Hash,
            infoHashV2: v2Hash,
            protocolVersion: version,
            totalSize: realSize,
            pieceLength: pieceLength,
            pieceCount: pieceCount,
            files: files,
            isPrivate: info["private"]?.integer == 1,
            trackers: parseTrackers(root),
            webSeeds: parseWebSeeds(root),
            comment: root["comment.utf-8"]?.string ?? root["comment"]?.string,
            createdBy: root["created by"]?.string,
            creationDate: root["creation date"]?.integer.flatMap { $0 > 0 ? Date(timeIntervalSince1970: TimeInterval($0)) : nil }
        )
        return Parsed(metadata: metadata, infoRange: info.range, symlinkTargets: symlinks)
    }

    // MARK: - v1

    private static func parseV1Files(info: BencodeNode, name: String) throws -> ([TorrentFileEntry], [Int: String]) {
        if let length = info["length"]?.integer {
            guard length >= 0 else { throw NexusError.invalidTorrent("negative file length") }
            let attr = info["attr"]?.string ?? ""
            var links: [Int: String] = [:]
            if attr.contains("l") { links[0] = try symlinkTarget(info["symlink path"]) }
            return ([TorrentFileEntry(index: 0, path: name, size: length, isPadFile: attr.contains("p"),
                                      isSymlink: attr.contains("l"))], links)
        }
        guard let list = info["files"]?.list, !list.isEmpty else {
            throw NexusError.invalidTorrent("missing length/files")
        }
        var result: [TorrentFileEntry] = []
        var links: [Int: String] = [:]
        result.reserveCapacity(list.count)
        for (i, entry) in list.enumerated() {
            guard let length = entry["length"]?.integer, length >= 0 else {
                throw NexusError.invalidTorrent("file \(i) has no valid length")
            }
            guard let pathList = (entry["path.utf-8"] ?? entry["path"])?.list, !pathList.isEmpty else {
                throw NexusError.invalidTorrent("file \(i) has no path")
            }
            var raw: [String] = []
            for component in pathList {
                guard let s = component.string else { throw NexusError.invalidTorrent("file \(i) path is not UTF-8") }
                try rejectSeparators(s)
                raw.append(s)
            }
            let attr = entry["attr"]?.string ?? ""
            let isPad = attr.contains("p")
            let isLink = attr.contains("l")
            // Pad files are never written to disk; keep their conventional ".pad/N" names verbatim.
            let components = isPad ? raw : try PathSafety.validatedComponents(of: raw.joined(separator: "/"))
            if isLink { links[i] = try symlinkTarget(entry["symlink path"]) }
            result.append(TorrentFileEntry(index: i, path: ([name] + components).joined(separator: "/"),
                                           size: length, isPadFile: isPad, isSymlink: isLink))
        }
        return (result, links)
    }

    // MARK: - v2

    private struct V2File {
        var components: [String]
        var length: Int64
        var isSymlink: Bool
        var symlink: String?
    }

    private static func parseV2Files(info: BencodeNode, name: String, pieceLength: Int) throws
        -> ([TorrentFileEntry], [Int: String], Int)
    {
        guard let tree = info["file tree"], tree.dictionary != nil else {
            throw NexusError.invalidTorrent("file tree is not a dictionary")
        }
        var leaves: [V2File] = []
        try walk(tree, prefix: [], into: &leaves)
        guard !leaves.isEmpty else { throw NexusError.invalidTorrent("empty file tree") }

        let singleFile = leaves.count == 1 && leaves[0].components.count == 1
        var entries: [TorrentFileEntry] = []
        var links: [Int: String] = [:]
        var pieces = 0
        for leaf in leaves {
            let path = singleFile ? leaf.components[0] : ([name] + leaf.components).joined(separator: "/")
            let index = entries.count
            if let target = leaf.symlink { links[index] = target }
            entries.append(TorrentFileEntry(index: index, path: path, size: leaf.length, isSymlink: leaf.isSymlink))
            pieces += Int((leaf.length + Int64(pieceLength) - 1) / Int64(pieceLength))
            // libtorrent aligns every v2 file (the last one included) to a piece boundary with an
            // implicit pad file named "<name>/.pad/<size>"; emulate it so file indices match.
            let remainder = leaf.length % Int64(pieceLength)
            if remainder != 0, !leaf.isSymlink {
                let pad = Int64(pieceLength) - remainder
                entries.append(TorrentFileEntry(index: entries.count, path: "\(name)/.pad/\(pad)", size: pad,
                                                isPadFile: true))
            }
        }
        return (entries, links, pieces)
    }

    private static func walk(_ node: BencodeNode, prefix: [String], into leaves: inout [V2File]) throws {
        guard let entries = node.dictionary else { throw NexusError.invalidTorrent("file tree node is not a dictionary") }
        for entry in entries {
            if entry.key.isEmpty {
                // Leaf: "" -> { length, pieces root, attr }
                guard !prefix.isEmpty else { throw NexusError.invalidTorrent("file tree leaf without a name") }
                guard let length = entry.value["length"]?.integer, length >= 0 else {
                    throw NexusError.invalidTorrent("file tree leaf without length")
                }
                let attr = entry.value["attr"]?.string ?? ""
                let isLink = attr.contains("l")
                if length > 0, !isLink {
                    guard let root = entry.value["pieces root"]?.bytes, root.count == 32 else {
                        throw NexusError.invalidTorrent("file tree leaf without a valid pieces root")
                    }
                }
                let target = isLink ? try symlinkTarget(entry.value["symlink path"]) : nil
                let components = try PathSafety.validatedComponents(of: prefix.joined(separator: "/"))
                leaves.append(V2File(components: components, length: length, isSymlink: isLink, symlink: target))
                continue
            }
            guard let key = String(data: entry.key, encoding: .utf8) else {
                throw NexusError.invalidTorrent("file tree key is not UTF-8")
            }
            try rejectSeparators(key)
            if key == ".." || key == "." { throw NexusError.pathTraversal(key) }
            try walk(entry.value, prefix: prefix + [key], into: &leaves)
        }
    }

    // MARK: - Helpers

    /// A single path component must not smuggle separators or traversal.
    private static func rejectSeparators(_ component: String) throws {
        if component.contains("/") || component.contains("\\") || component == ".." || component.contains("\0") {
            throw NexusError.pathTraversal(component)
        }
    }

    private static func symlinkTarget(_ node: BencodeNode?) throws -> String {
        guard let list = node?.list, !list.isEmpty else { throw NexusError.invalidTorrent("symlink without target") }
        var parts: [String] = []
        for c in list {
            guard let s = c.string else { throw NexusError.invalidTorrent("symlink target is not UTF-8") }
            try rejectSeparators(s)
            parts.append(s)
        }
        return try PathSafety.validatedComponents(of: parts.joined(separator: "/")).joined(separator: "/")
    }

    private static func parseTrackers(_ root: BencodeNode) -> [[String]] {
        var tiers: [[String]] = []
        if let list = root["announce-list"]?.list {
            for tier in list {
                let urls = (tier.list ?? []).compactMap { $0.string }.filter { TrackerURLValidator.isValid($0) }
                if !urls.isEmpty { tiers.append(urls) }
            }
        }
        if tiers.isEmpty, let announce = root["announce"]?.string, TrackerURLValidator.isValid(announce) {
            tiers = [[announce]]
        }
        return tiers
    }

    private static func parseWebSeeds(_ root: BencodeNode) -> [String] {
        var seeds: [String] = []
        if let s = root["url-list"]?.string { seeds = [s] } else if let l = root["url-list"]?.list {
            seeds = l.compactMap { $0.string }
        }
        return seeds.filter { s in
            guard let u = URL(string: s), let scheme = u.scheme?.lowercased() else { return false }
            return (scheme == "http" || scheme == "https") && u.host?.isEmpty == false
        }
    }
}

extension Digest {
    /// Lowercase hexadecimal representation.
    var hexString: String { map { String(format: "%02x", $0) }.joined() }
}
