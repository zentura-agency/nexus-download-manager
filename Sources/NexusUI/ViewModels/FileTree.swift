import Foundation
import NexusCore

/// Node of a torrent's file hierarchy (folders and files).
struct FileTreeNode: Identifiable, Hashable, Sendable {
    /// Relative path (unique within a torrent).
    var id: String
    var name: String
    /// File index for leaves; nil for folders.
    var fileIndex: Int?
    /// Total size of the file or of all files below the folder.
    var size: Int64
    /// Children for folders (`nil` for files so `OutlineGroup` treats them as leaves).
    var children: [FileTreeNode]?
    /// All file indices at or below this node.
    var fileIndices: [Int]

    var isFolder: Bool { children != nil }
}

/// Tri-state checkbox value.
enum CheckState: Sendable { case on, off, mixed }

/// Builds and edits file trees (pure functions, unit tested).
enum FileTree {
    /// Builds a sorted tree (folders first, then case-insensitive name) skipping pad files.
    static func build(_ files: [TorrentFileEntry]) -> [FileTreeNode] {
        final class Builder {
            var children: [String: Builder] = [:]
            var file: TorrentFileEntry?
        }
        let root = Builder()
        for file in files where !file.isPadFile {
            let parts = file.path.split(separator: "/").map(String.init)
            guard !parts.isEmpty else { continue }
            var node = root
            for part in parts {
                if let next = node.children[part] {
                    node = next
                } else {
                    let next = Builder()
                    node.children[part] = next
                    node = next
                }
            }
            node.file = file
        }
        func convert(_ builder: Builder, name: String, path: String) -> FileTreeNode {
            if let file = builder.file, builder.children.isEmpty {
                return FileTreeNode(id: path, name: name, fileIndex: file.index, size: file.size,
                                    children: nil, fileIndices: [file.index])
            }
            let kids = builder.children
                .map { convert($0.value, name: $0.key, path: path.isEmpty ? $0.key : path + "/" + $0.key) }
                .sorted(by: ordering)
            return FileTreeNode(id: path, name: name, fileIndex: nil, size: kids.reduce(0) { $0 + $1.size },
                                children: kids, fileIndices: kids.flatMap(\.fileIndices))
        }
        return root.children
            .map { convert($0.value, name: $0.key, path: $0.key) }
            .sorted(by: ordering)
    }

    private static func ordering(_ a: FileTreeNode, _ b: FileTreeNode) -> Bool {
        if a.isFolder != b.isFolder { return a.isFolder }
        return a.name.localizedStandardCompare(b.name) == .orderedAscending
    }

    /// Checkbox state of `node` given per-file priorities (missing = normal = selected).
    static func checkState(of node: FileTreeNode, priorities: [Int: TorrentFilePriority]) -> CheckState {
        let selected = node.fileIndices.filter { (priorities[$0] ?? .normal) != .skip }.count
        if selected == 0 { return .off }
        return selected == node.fileIndices.count ? .on : .mixed
    }

    /// Toggles a node: a fully selected node is deselected, otherwise everything below is selected.
    static func toggling(_ node: FileTreeNode, in priorities: [Int: TorrentFilePriority]) -> [Int: TorrentFilePriority] {
        let target: TorrentFilePriority = checkState(of: node, priorities: priorities) == .on ? .skip : .normal
        return setting(node.fileIndices, to: target, in: priorities)
    }

    static func setting(_ indices: [Int], to priority: TorrentFilePriority,
                        in priorities: [Int: TorrentFilePriority]) -> [Int: TorrentFilePriority] {
        var result = priorities
        for i in indices { result[i] = priority }
        return result
    }

    /// Total bytes of selected files.
    static func selectedSize(_ files: [TorrentFileEntry], priorities: [Int: TorrentFilePriority]) -> Int64 {
        files.filter { !$0.isPadFile && (priorities[$0.index] ?? .normal) != .skip }.reduce(0) { $0 + $1.size }
    }

    /// Uniform priority of a node, or nil when its files differ.
    static func uniformPriority(of node: FileTreeNode, priorities: [Int: TorrentFilePriority]) -> TorrentFilePriority? {
        let values = Set(node.fileIndices.map { priorities[$0] ?? .normal })
        return values.count == 1 ? values.first : nil
    }
}
