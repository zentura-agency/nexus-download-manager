import Foundation
import Observation
import NexusCore

/// Which downloads a table shows (from the sidebar).
enum DownloadScope: Hashable, Sendable {
    case status(DownloadFilter)
    case category(Int64)
}

/// Complete filter state for the downloads table.
struct DownloadQuery: Hashable, Sendable {
    var scope: DownloadScope = .status(.all)
    var searchText: String = ""
    /// Empty = every kind.
    var kinds: Set<DownloadKind> = []
    /// nil = every queue.
    var queueID: Int64?
}

/// Search, filter and sort state of the downloads table. The filtering/sorting logic lives in
/// static pure functions so it can be unit tested without views.
@MainActor @Observable
final class DownloadListViewModel {
    var searchText = ""
    var kinds: Set<DownloadKind> = []
    var queueFilter: Int64?
    var sortOrder: [KeyPathComparator<DownloadRow>] = [KeyPathComparator(\DownloadRow.createdAt, order: .reverse)]

    var hasActiveFilters: Bool { !kinds.isEmpty || queueFilter != nil }

    func query(for scope: DownloadScope) -> DownloadQuery {
        DownloadQuery(scope: scope, searchText: searchText, kinds: kinds, queueID: queueFilter)
    }

    func clearFilters() {
        kinds = []
        queueFilter = nil
    }

    func toggle(_ kind: DownloadKind) {
        if kinds.contains(kind) { kinds.remove(kind) } else { kinds.insert(kind) }
    }

    /// Filtered and sorted rows for `scope`.
    func visibleRows(_ rows: [DownloadRow], scope: DownloadScope, categories: [DownloadCategory],
                     defaultQueueID: Int64?) -> [DownloadRow] {
        let q = query(for: scope)
        let filtered = rows.filter {
            Self.matches($0.item, query: q, categories: categories, defaultQueueID: defaultQueueID)
        }
        return Self.sorted(filtered, using: sortOrder)
    }

    // MARK: - Pure functions

    /// Category of an item: its explicit category, else classified by file name.
    nonisolated static func effectiveCategoryID(of item: DownloadItem, categories: [DownloadCategory]) -> Int64 {
        if let id = item.categoryID, categories.contains(where: { $0.id == id }) { return id }
        return CategoryClassifier.classify(fileName: item.fileName, categories: categories.isEmpty ? CategoryClassifier.builtIn : categories)
    }

    /// Case- and diacritic-insensitive search over file name, URL host and URL path.
    /// Every whitespace-separated token must match.
    nonisolated static func matchesSearch(_ item: DownloadItem, text: String) -> Bool {
        let tokens = text.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !tokens.isEmpty else { return true }
        let haystacks = [item.fileName, item.url.host ?? "", item.url.path, item.finalURL?.host ?? ""]
        return tokens.allSatisfy { token in haystacks.contains { $0.localizedStandardContains(token) } }
    }

    /// Whether `item` passes every part of `query`.
    nonisolated static func matches(_ item: DownloadItem, query: DownloadQuery, categories: [DownloadCategory],
                                    defaultQueueID: Int64?) -> Bool {
        switch query.scope {
        case .status(let filter):
            guard filter.matches(item.status) else { return false }
        case .category(let id):
            guard effectiveCategoryID(of: item, categories: categories) == id else { return false }
        }
        if !query.kinds.isEmpty, !query.kinds.contains(item.kind) { return false }
        if let queue = query.queueID, (item.queueID ?? defaultQueueID) != queue { return false }
        return matchesSearch(item, text: query.searchText)
    }

    /// Filters plain items (used by tests and non-table consumers).
    nonisolated static func filter(_ items: [DownloadItem], query: DownloadQuery, categories: [DownloadCategory],
                                   defaultQueueID: Int64? = nil) -> [DownloadItem] {
        items.filter { matches($0, query: query, categories: categories, defaultQueueID: defaultQueueID) }
    }

    /// Sorts rows by the table's comparators, falling back to newest-first for ties.
    static func sorted(_ rows: [DownloadRow], using comparators: [KeyPathComparator<DownloadRow>]) -> [DownloadRow] {
        let fallback = KeyPathComparator(\DownloadRow.createdAt, order: .reverse)
        return rows.sorted(using: comparators + [fallback])
    }
}
