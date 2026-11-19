import Foundation
import Observation
import NexusCore

/// Search/filter/sort state of the torrents table.
@MainActor @Observable
final class TorrentListViewModel {
    var searchText = ""
    var sortOrder: [KeyPathComparator<TorrentRow>] = [KeyPathComparator(\TorrentRow.addedAt, order: .reverse)]

    func visibleRows(_ rows: [TorrentRow], filter: TorrentFilter) -> [TorrentRow] {
        let filtered = rows.filter {
            Self.matches(name: $0.item.name, infoHash: $0.item.infoHash, state: $0.state,
                         isPaused: $0.item.isPaused, filter: filter, searchText: searchText)
        }
        return Self.sorted(filtered, using: sortOrder)
    }

    // MARK: - Pure functions

    /// Search matches the name (token-wise, case/diacritic-insensitive) or an info-hash prefix.
    nonisolated static func matchesSearch(name: String, infoHash: String, text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return true }
        if trimmed.count >= 6, infoHash.lowercased().hasPrefix(trimmed.lowercased()) { return true }
        let tokens = trimmed.split(whereSeparator: \.isWhitespace).map(String.init)
        return tokens.allSatisfy { name.localizedStandardContains($0) }
    }

    nonisolated static func matches(name: String, infoHash: String, state: TorrentState, isPaused: Bool,
                                    filter: TorrentFilter, searchText: String) -> Bool {
        filter.matches(state: state, isPaused: isPaused) && matchesSearch(name: name, infoHash: infoHash, text: searchText)
    }

    /// Filters plain items by persisted state.
    nonisolated static func filter(_ items: [TorrentItem], filter: TorrentFilter, searchText: String) -> [TorrentItem] {
        items.filter {
            matches(name: $0.name, infoHash: $0.infoHash, state: $0.state, isPaused: $0.isPaused,
                    filter: filter, searchText: searchText)
        }
    }

    static func sorted(_ rows: [TorrentRow], using comparators: [KeyPathComparator<TorrentRow>]) -> [TorrentRow] {
        rows.sorted(using: comparators + [KeyPathComparator(\TorrentRow.addedAt, order: .reverse)])
    }
}

/// Torrent link helpers.
enum TorrentLinks {
    /// The stored magnet URI, or one built from the info-hash(es) and display name.
    static func magnet(for item: TorrentItem) -> String {
        if let uri = item.magnetURI, !uri.isEmpty { return uri }
        var parts: [String] = []
        if let v1 = item.infoHashV1 ?? (item.infoHash.count == 40 ? item.infoHash : nil) {
            parts.append("xt=urn:btih:\(v1.lowercased())")
        }
        if let v2 = item.infoHashV2 ?? (item.infoHash.count == 64 ? item.infoHash : nil) {
            parts.append("xt=urn:btmh:1220\(v2.lowercased())")
        }
        let allowed = CharacterSet.urlQueryAllowed.subtracting(CharacterSet(charactersIn: "&=+#"))
        if let dn = item.name.addingPercentEncoding(withAllowedCharacters: allowed), !dn.isEmpty {
            parts.append("dn=\(dn)")
        }
        return "magnet:?" + parts.joined(separator: "&")
    }

    /// Content location of a torrent on disk.
    static func contentURL(for item: TorrentItem) -> URL {
        URL(fileURLWithPath: item.savePath, isDirectory: true).appendingPathComponent(item.name)
    }
}
