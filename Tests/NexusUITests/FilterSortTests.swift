import Testing
import Foundation
@testable import NexusCore
@testable import NexusUI

@Suite("Download filtering, search and sorting")
@MainActor
struct DownloadFilterSortTests {
    let items: [DownloadItem] = [
        Fixtures.download("ubuntu.iso", status: .downloading, total: 4_000, downloaded: 1_000, minutesAgo: 5),
        Fixtures.download("Movie Night.mkv", status: .completed, total: 9_000, downloaded: 9_000, minutesAgo: 10),
        Fixtures.download("song.mp3", status: .paused, total: 2_000, downloaded: 500, minutesAgo: 1),
        Fixtures.download("report.pdf", status: .failed, total: nil, minutesAgo: 20),
        Fixtures.download("setup.dmg", status: .queued, total: 6_000, url: "ftp://files.example.org/pub/setup.dmg",
                          queueID: 2, kind: .ftp, minutesAgo: 3),
        Fixtures.download("stream.ts", status: .cancelled, categoryID: CategoryClassifier.documentsID, kind: .hls),
    ]
    let categories = CategoryClassifier.builtIn

    private func names(_ query: DownloadQuery, defaultQueue: Int64? = 1) -> Set<String> {
        Set(DownloadListViewModel.filter(items, query: query, categories: categories, defaultQueueID: defaultQueue).map(\.fileName))
    }

    @Test("Status filters map download states to sidebar sections")
    func statusFilters() {
        #expect(names(DownloadQuery(scope: .status(.all))).count == 6)
        #expect(names(DownloadQuery(scope: .status(.downloading))) == ["ubuntu.iso"])
        #expect(names(DownloadQuery(scope: .status(.queued))) == ["setup.dmg"])
        #expect(names(DownloadQuery(scope: .status(.paused))) == ["song.mp3"])
        #expect(names(DownloadQuery(scope: .status(.completed))) == ["Movie Night.mkv"])
        #expect(names(DownloadQuery(scope: .status(.failed))) == ["report.pdf", "stream.ts"])
    }

    @Test("Category scope uses the explicit category, else classifies by extension")
    func categoryScope() {
        #expect(names(DownloadQuery(scope: .category(CategoryClassifier.videosID))) == ["Movie Night.mkv"])
        #expect(names(DownloadQuery(scope: .category(CategoryClassifier.documentsID))) == ["report.pdf", "stream.ts"])
        #expect(names(DownloadQuery(scope: .category(CategoryClassifier.programsID))) == ["setup.dmg"])
        #expect(names(DownloadQuery(scope: .category(CategoryClassifier.musicID))) == ["song.mp3"])
        #expect(names(DownloadQuery(scope: .category(CategoryClassifier.archivesID))) == ["ubuntu.iso"])
        #expect(names(DownloadQuery(scope: .category(CategoryClassifier.othersID))).isEmpty)
    }

    @Test("Search matches every token case-insensitively in name and host")
    func search() {
        #expect(names(DownloadQuery(searchText: "movie night")) == ["Movie Night.mkv"])
        #expect(names(DownloadQuery(searchText: "NIGHT mkv")) == ["Movie Night.mkv"])
        #expect(names(DownloadQuery(searchText: "files.example.org")) == ["setup.dmg"])
        #expect(names(DownloadQuery(searchText: "pub")) == ["setup.dmg"])
        #expect(names(DownloadQuery(searchText: "zzz-nothing")).isEmpty)
        #expect(names(DownloadQuery(searchText: "   ")).count == 6)
    }

    @Test("Kind and queue filters combine with the scope")
    func kindAndQueue() {
        #expect(names(DownloadQuery(kinds: [.ftp])) == ["setup.dmg"])
        #expect(names(DownloadQuery(kinds: [.ftp, .hls])) == ["setup.dmg", "stream.ts"])
        #expect(names(DownloadQuery(queueID: 2)) == ["setup.dmg"])
        #expect(names(DownloadQuery(queueID: 1)).count == 5, "items without a queue belong to the default queue")
        #expect(names(DownloadQuery(scope: .status(.failed), kinds: [.hls])) == ["stream.ts"])
    }

    @Test("Rows sort through KeyPathComparator in both directions")
    func sorting() {
        let rows = items.map { DownloadRow(item: $0) }
        let byName = DownloadListViewModel.sorted(rows, using: [KeyPathComparator(\DownloadRow.fileName)]).map(\.fileName)
        #expect(byName == ["Movie Night.mkv", "report.pdf", "setup.dmg", "song.mp3", "stream.ts", "ubuntu.iso"])
        let byNameDesc = DownloadListViewModel.sorted(rows, using: [KeyPathComparator(\DownloadRow.fileName, order: .reverse)]).map(\.fileName)
        #expect(byNameDesc == byName.reversed())
        let bySize = DownloadListViewModel.sorted(rows, using: [KeyPathComparator(\DownloadRow.sizeSortKey)]).map(\.fileName)
        #expect(bySize == ["report.pdf", "song.mp3", "ubuntu.iso", "setup.dmg", "Movie Night.mkv", "stream.ts"])
        let byDate = DownloadListViewModel.sorted(rows, using: [KeyPathComparator(\DownloadRow.createdAt, order: .reverse)]).map(\.fileName)
        #expect(byDate.first == "stream.ts")
        #expect(byDate.last == "report.pdf")
    }

    @Test("Speed and progress sorting use live snapshots")
    func liveSorting() {
        let rows = items.map { DownloadRow(item: $0) }
        let ubuntu = rows[0]
        ubuntu.snapshot = Fixtures.snapshot(for: ubuntu.item, downloaded: 3_900, speed: 5_000)
        let bySpeed = DownloadListViewModel.sorted(rows, using: [KeyPathComparator(\DownloadRow.speedSortKey, order: .reverse)])
        #expect(bySpeed.first?.fileName == "ubuntu.iso")
        let byProgress = DownloadListViewModel.sorted(rows, using: [KeyPathComparator(\DownloadRow.progressSortKey, order: .reverse)])
        #expect(byProgress.prefix(2).map(\.fileName) == ["Movie Night.mkv", "ubuntu.iso"])
        #expect(ubuntu.fraction == 3_900.0 / 4_000.0)
        #expect(ubuntu.status == .downloading)
    }

    @Test("Visible rows apply the view model's search, filters and sort")
    func visibleRows() {
        let vm = DownloadListViewModel()
        let rows = items.map { DownloadRow(item: $0) }
        vm.searchText = "ub"
        vm.sortOrder = [KeyPathComparator(\DownloadRow.fileName)]
        let visible = vm.visibleRows(rows, scope: .status(.all), categories: categories, defaultQueueID: 1).map(\.fileName)
        #expect(visible == ["setup.dmg", "ubuntu.iso"])
        vm.toggle(.ftp)
        #expect(vm.hasActiveFilters)
        #expect(vm.visibleRows(rows, scope: .status(.all), categories: categories, defaultQueueID: 1).map(\.fileName) == ["setup.dmg"])
        vm.clearFilters()
        #expect(!vm.hasActiveFilters)
    }
}

@Suite("Torrent filtering, search and sorting")
@MainActor
struct TorrentFilterSortTests {
    let items: [TorrentItem] = [
        Fixtures.torrent("Debian DVD", state: .downloading, progress: 0.3, minutesAgo: 3),
        Fixtures.torrent("Arch Linux", state: .seeding, progress: 1, uploaded: 300, downloaded: 100, minutesAgo: 1),
        Fixtures.torrent("Fedora", state: .finished, progress: 1, minutesAgo: 2),
        Fixtures.torrent("Mint", state: .paused, isPaused: true, progress: 0.7, hash: "f00dbabe" + String(repeating: "0", count: 32)),
        Fixtures.torrent("Gentoo Stage3", state: .downloadingMetadata, progress: 0),
    ]

    private func names(_ filter: TorrentFilter, _ search: String = "") -> Set<String> {
        Set(TorrentListViewModel.filter(items, filter: filter, searchText: search).map(\.name))
    }

    @Test("Torrent filters")
    func filters() {
        #expect(names(.all).count == 5)
        #expect(names(.downloading) == ["Debian DVD", "Gentoo Stage3"])
        #expect(names(.seeding) == ["Arch Linux"])
        #expect(names(.completed) == ["Arch Linux", "Fedora"])
        #expect(names(.paused) == ["Mint"])
    }

    @Test("Torrent search by name tokens and info-hash prefix")
    func search() {
        #expect(names(.all, "linux arch") == ["Arch Linux"])
        #expect(names(.all, "F00DBABE") == ["Mint"])
        #expect(names(.all, "f00d") .isEmpty, "short strings are not treated as hash prefixes")
        #expect(names(.all, "stage") == ["Gentoo Stage3"])
    }

    @Test("Torrent rows sort by ratio and live rates")
    func sorting() {
        let rows = items.map { TorrentRow(item: $0) }
        rows[0].stats = Fixtures.stats(for: rows[0].item, down: 9_000, up: 10)
        rows[1].stats = Fixtures.stats(for: rows[1].item, down: 0, up: 5_000)
        let byDown = TorrentListViewModel.sorted(rows, using: [KeyPathComparator(\TorrentRow.downSortKey, order: .reverse)])
        #expect(byDown.first?.name == "Debian DVD")
        let byUp = TorrentListViewModel.sorted(rows, using: [KeyPathComparator(\TorrentRow.upSortKey, order: .reverse)])
        #expect(byUp.first?.name == "Arch Linux")
        let byRatio = TorrentListViewModel.sorted(rows, using: [KeyPathComparator(\TorrentRow.ratioSortKey, order: .reverse)])
        #expect(byRatio.first?.name == "Arch Linux")
        #expect(rows[1].ratio == 3)
        let byName = TorrentListViewModel.sorted(rows, using: [KeyPathComparator(\TorrentRow.name)]).map(\.name)
        #expect(byName == ["Arch Linux", "Debian DVD", "Fedora", "Gentoo Stage3", "Mint"])
    }
}

@Suite("Sidebar counts")
struct SidebarCountTests {
    @Test("Counts per status, category and torrent filter")
    func counts() {
        let downloads = [
            Fixtures.download("a.zip", status: .downloading),
            Fixtures.download("b.zip", status: .completed),
            Fixtures.download("c.mp4", status: .failed),
            Fixtures.download("d.pdf", status: .queued),
            Fixtures.download("e.pdf", status: .created),
            Fixtures.download("f.bin", status: .paused, categoryID: CategoryClassifier.videosID),
        ]
        let torrents: [(state: TorrentState, isPaused: Bool)] = [(.downloading, false), (.seeding, false), (.finished, false), (.paused, true)]
        let counts = SidebarCounts.compute(downloads: downloads, torrents: torrents, categories: CategoryClassifier.builtIn)
        #expect(counts.count(for: .downloads(.all)) == 6)
        #expect(counts.count(for: .downloads(.downloading)) == 1)
        #expect(counts.count(for: .downloads(.queued)) == 2)
        #expect(counts.count(for: .downloads(.paused)) == 1)
        #expect(counts.count(for: .downloads(.completed)) == 1)
        #expect(counts.count(for: .downloads(.failed)) == 1)
        #expect(counts.count(for: .category(CategoryClassifier.archivesID)) == 2)
        #expect(counts.count(for: .category(CategoryClassifier.videosID)) == 2)
        #expect(counts.count(for: .category(CategoryClassifier.documentsID)) == 2)
        #expect(counts.count(for: .category(CategoryClassifier.othersID)) == 0)
        #expect(counts.count(for: .torrents(.all)) == 4)
        #expect(counts.count(for: .torrents(.downloading)) == 1)
        #expect(counts.count(for: .torrents(.seeding)) == 1)
        #expect(counts.count(for: .torrents(.completed)) == 2)
        #expect(counts.count(for: .torrents(.paused)) == 1)
        #expect(counts.count(for: .dashboard) == nil)
    }
}
