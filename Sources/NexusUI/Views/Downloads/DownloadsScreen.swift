import SwiftUI
import NexusCore

/// Downloads list for a sidebar scope (status filter or category) with search, filters, toolbar
/// and the details inspector.
struct DownloadsScreen: View {
    /// Column widths (U1). Name is flexible; the others' ideal widths plus Name's minimum must fit
    /// the list area of the default window, so nothing is pushed into a sideways scroller.
    static let nameMinWidth: CGFloat = 100
    static let idealWidths: [String: CGFloat] = ["Size": 75, "Progress": 120, "Speed": 75, "ETA": 55,
                                                 "Status": 100, "Category": 85, "Date Added": 115]
    /// W3: smallest widths, chosen so all eight columns fit the list area of the *minimum* window
    /// (900 pt − 230 pt sidebar). Columns shrink towards these before any sideways scroller appears.
    static let minWidths: [String: CGFloat] = ["Size": 54, "Progress": 62, "Speed": 52, "ETA": 36,
                                               "Status": 80, "Category": 56, "Date Added": 64]
    /// Per-column gap the table adds (cell padding + divider).
    static let columnGap: CGFloat = 17 // measured live: header separators sit ~17 pt beyond the set widths

    /// Widths for every fixed column so that Name's minimum, the columns and their gaps fit in
    /// `available`. Between the minimums and the ideals the columns grow proportionally; above
    /// the ideals Name takes the rest.
    static func columnWidths(available: CGFloat) -> [String: CGFloat] {
        let gaps = CGFloat(idealWidths.count + 1) * columnGap
        let room = max(0, available - nameMinWidth - gaps - 16) // 16: vertical scroller
        let minSum = minWidths.values.reduce(0, +)
        let idealSum = idealWidths.values.reduce(0, +)
        let t = idealSum > minSum ? min(1, max(0, (room - minSum) / (idealSum - minSum))) : 1
        var out: [String: CGFloat] = [:]
        for (k, ideal) in idealWidths {
            let lo = minWidths[k] ?? ideal
            out[k] = (lo + (ideal - lo) * t).rounded(.down)
        }
        return out
    }

    let model: AppModel
    let scope: DownloadScope

    var body: some View {
        @Bindable var list = model.downloadList
        @Bindable var coordinator = model.coordinator
        let rows = list.visibleRows(model.downloads.rows, scope: scope, categories: model.categories,
                                    defaultQueueID: model.defaultQueueID)
        content(rows: rows)
            .searchable(text: $list.searchText, placement: .toolbar, prompt: "Search downloads")
            .toolbar { DownloadsToolbar(model: model) }
            .inspector(isPresented: $coordinator.showDownloadInspector) {
                inspector
                    .inspectorColumnWidth(min: 280, ideal: 340, max: 480)
            }
            .navigationTitle(title)
            .navigationSubtitle("\(rows.count) item\(rows.count == 1 ? "" : "s")")
    }

    private var title: String {
        switch scope {
        case .status(let f): return f.title
        case .category(let id): return model.category(id)?.name ?? "Category"
        }
    }

    @ViewBuilder
    private func content(rows: [DownloadRow]) -> some View {
        if model.loadState != .loaded {
            LoadingStateView(message: "Loading downloads…")
        } else if rows.isEmpty {
            emptyState
        } else {
            // W3: column widths follow the space the list actually has (window size, open inspector).
            GeometryReader { geo in
                DownloadsTable(model: model, rows: rows,
                               widths: DownloadsScreen.columnWidths(available: geo.size.width))
            }
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        let list = model.downloadList
        if !list.searchText.isEmpty || list.hasActiveFilters {
            EmptyStateView("No Matches", systemImage: "magnifyingglass",
                           message: "No downloads match the current search or filters.",
                           actionTitle: "Clear Search and Filters") {
                list.searchText = ""
                list.clearFilters()
            }
        } else {
            EmptyStateView("No Downloads", systemImage: "arrow.down.circle",
                           message: "Add a URL, paste a link or drop it onto this window.",
                           actionTitle: "New Download…") {
                model.coordinator.present(.addDownload(AddDownloadPrefill()))
            }
        }
    }

    @ViewBuilder
    private var inspector: some View {
        let selection = model.coordinator.downloadSelection
        if selection.count == 1, let id = selection.first, model.downloads.row(id) != nil {
            DownloadDetailView(model: model, downloadID: id)
                .id(id)
        } else {
            EmptyStateView(selection.isEmpty ? "No Selection" : "\(selection.count) Downloads Selected",
                           systemImage: "info.circle",
                           message: "Select a single download to see its details.")
        }
    }
}

/// The sortable, multi-selection downloads table.
struct DownloadsTable: View {
    let model: AppModel
    let rows: [DownloadRow]
    var widths: [String: CGFloat] = DownloadsScreen.idealWidths

    var body: some View {
        @Bindable var list = model.downloadList
        @Bindable var coordinator = model.coordinator
        let categories = model.categories
        Table(of: DownloadRow.self, selection: $coordinator.downloadSelection, sortOrder: $list.sortOrder) {
            TableColumn("Name", value: \.fileName) { row in
                DownloadNameCell(row: row, categories: categories)
            }
            .width(min: DownloadsScreen.nameMinWidth) // flexible: takes the remaining width, so the table fits without a sideways scroller (U1)
            TableColumn("Size", value: \.sizeSortKey) { row in
                DownloadSizeCell(row: row)
            }
            .width(widths["Size"] ?? DownloadsScreen.idealWidths["Size"]!)
            TableColumn("Progress", value: \.progressSortKey) { row in
                DownloadProgressCell(row: row)
            }
            .width(widths["Progress"] ?? DownloadsScreen.idealWidths["Progress"]!)
            TableColumn("Speed", value: \.speedSortKey) { row in
                DownloadSpeedCell(row: row)
            }
            .width(widths["Speed"] ?? DownloadsScreen.idealWidths["Speed"]!)
            TableColumn("ETA", value: \.etaSortKey) { row in
                DownloadETACell(row: row)
            }
            .width(widths["ETA"] ?? DownloadsScreen.idealWidths["ETA"]!)
            TableColumn("Status", value: \.statusName) { row in
                DownloadStatusCell(row: row)
            }
            .width(widths["Status"] ?? DownloadsScreen.idealWidths["Status"]!)
            TableColumn("Category", value: \.categorySortKey) { row in
                DownloadCategoryCell(row: row, categories: categories)
            }
            .width(widths["Category"] ?? DownloadsScreen.idealWidths["Category"]!)
            TableColumn("Date Added", value: \.createdAt) { row in
                Text(row.item.createdAt, format: .dateTime.year().month(.abbreviated).day().hour().minute())
                    .font(Typography.caption)
                    .foregroundStyle(Palette.secondaryLabel)
            }
            .width(widths["Date Added"] ?? DownloadsScreen.idealWidths["Date Added"]!)
        } rows: {
            ForEach(rows) { row in
                TableRow(row)
                    .itemProvider { Self.dragProvider(for: row) }
            }
        }
        .contextMenu(forSelectionType: UUID.self) { ids in
            DownloadContextMenu(model: model, ids: Array(ids))
        } primaryAction: { ids in
            if ids.count == 1, let id = ids.first, model.downloads.row(id)?.status == .completed {
                model.openDownload(id)
            } else {
                coordinator.showDownloadInspector = true
            }
        }
        .onKeyPress(.space) {
            let ids = Array(coordinator.downloadSelection)
            guard !ids.isEmpty else { return .ignored }
            Task { await model.toggleDownloads(ids) }
            return .handled
        }
        .accessibilityLabel("Downloads")
    }

    /// Completed rows can be dragged out as file URLs.
    static func dragProvider(for row: DownloadRow) -> NSItemProvider? {
        guard row.item.status == .completed else { return nil }
        let url = row.item.destinationURL
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return NSItemProvider(object: url as NSURL)
    }
}

// MARK: - Cells (each observes only its own row)

struct DownloadNameCell: View {
    let row: DownloadRow
    let categories: [DownloadCategory]

    var body: some View {
        let categoryID = DownloadListViewModel.effectiveCategoryID(of: row.item, categories: categories)
        let symbol = categories.first { $0.id == categoryID }?.symbolName ?? "doc"
        Label {
            Text(row.item.fileName)
                .lineLimit(1)
                .truncationMode(.middle)
        } icon: {
            Image(systemName: symbol)
                .foregroundStyle(Palette.secondaryLabel)
        }
        .help(URLValidator.redacted(row.item.url))
        .accessibilityLabel(row.item.fileName)
    }
}

struct DownloadSizeCell: View {
    let row: DownloadRow
    var body: some View {
        Text(Formatting.bytes(row.totalBytes))
            .font(Typography.numeric)
            .foregroundStyle(Palette.secondaryLabel)
    }
}

struct DownloadProgressCell: View {
    let row: DownloadRow
    var body: some View {
        ProgressWithPercent(fraction: row.fraction, tone: row.status.tone)
            .accessibilityElement()
            .accessibilityLabel("Progress for \(row.item.fileName)")
            .accessibilityValue(Formatting.percent(row.fraction))
    }
}

struct DownloadSpeedCell: View {
    let row: DownloadRow
    var body: some View {
        Text(row.status.isActive ? Formatting.speed(row.bytesPerSecond) : "—")
            .font(Typography.numeric)
            .accessibilityLabel("Speed")
            .accessibilityValue(row.status.isActive ? Formatting.speed(row.bytesPerSecond) : "Not transferring")
    }
}

struct DownloadETACell: View {
    let row: DownloadRow
    var body: some View {
        Text(Formatting.duration(row.eta))
            .font(Typography.numeric)
            .foregroundStyle(Palette.secondaryLabel)
            .accessibilityLabel("Time remaining")
    }
}

struct DownloadStatusCell: View {
    let row: DownloadRow
    var body: some View {
        StatusBadge(row.status)
            .help(row.item.errorMessage ?? row.status.displayName)
    }
}

struct DownloadCategoryCell: View {
    let row: DownloadRow
    let categories: [DownloadCategory]
    var body: some View {
        let id = DownloadListViewModel.effectiveCategoryID(of: row.item, categories: categories)
        Text(categories.first { $0.id == id }?.name ?? "Others")
            .foregroundStyle(Palette.secondaryLabel)
            .lineLimit(1)
    }
}
