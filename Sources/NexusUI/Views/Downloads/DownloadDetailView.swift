import SwiftUI
import NexusCore

/// Inspector showing everything about one download.
struct DownloadDetailView: View {
    let model: AppModel
    @ViewState private var viewModel: DownloadDetailViewModel

    init(model: AppModel, downloadID: UUID) {
        self.model = model
        _viewModel = ViewState(initialValue: DownloadDetailViewModel(model: model, downloadID: downloadID))
    }

    var body: some View {
        Group {
            if let row = viewModel.row {
                ScrollView {
                    VStack(alignment: .leading, spacing: Spacing.l) {
                        DownloadOverviewSection(row: row)
                        segmentsSection(row: row)
                        DownloadActionsSection(model: model, row: row)
                        DetailGrid(title: "Source", rows: sourceRows(row.item))
                        DetailGrid(title: "File", rows: fileRows(row.item))
                        DetailGrid(title: "Dates", rows: dateRows(row.item))
                        integritySection(row.item)
                        safetySection(row.item)
                        if let error = row.item.errorMessage, !error.isEmpty {
                            VStack(alignment: .leading, spacing: Spacing.xs) {
                                SectionHeader("Error")
                                Text(error)
                                    .foregroundStyle(StatusTone.error.color)
                                    .textSelection(.enabled)
                            }
                        }
                    }
                    .padding(Spacing.l)
                }
            } else {
                EmptyStateView("Download Removed", systemImage: "trash", message: "This download no longer exists.")
            }
        }
        .task { await viewModel.load() }
    }

    /// Text shown when a download has no byte ranges to list. Site videos and HLS/DASH streams are
    /// fetched by their own engines (not in ranges), so "appears once the download starts" would
    /// never come true for them.
    nonisolated static func noSegmentsMessage(kind: DownloadKind, supportsRanges: Bool?) -> String {
        switch kind {
        case .site: return "Downloaded by the site engine, so there are no segment details."
        case .hls, .dash: return "Streamed in pieces from a playlist, so there are no segment details."
        case .http, .ftp:
            return supportsRanges == false ? "The server doesn't support ranges; a single connection is used."
                                           : "Segment details appear once the download starts."
        }
    }

    @ViewBuilder
    private func segmentsSection(row: DownloadRow) -> some View {
        let segments = viewModel.segments
        VStack(alignment: .leading, spacing: Spacing.s) {
            SectionHeader("Segments", subtitle: segments.isEmpty ? nil : "\(segments.count) ranges · \(row.activeConnections) active connections")
            if segments.isEmpty {
                Text(Self.noSegmentsMessage(kind: row.item.kind, supportsRanges: row.item.supportsRanges))
                    .font(Typography.caption)
                    .foregroundStyle(Palette.secondaryLabel)
            } else {
                SegmentedProgressBar(segments: segments, totalBytes: row.totalBytes)
                SegmentListView(segments: segments)
            }
        }
    }

    private func sourceRows(_ item: DownloadItem) -> [DetailGrid.Row] {
        [
            .init("URL", item.url.absoluteString, selectable: true),
            .init("Final URL", item.finalURL?.absoluteString ?? "—", selectable: true),
            .init("Referrer", item.referrer?.absoluteString ?? "—", selectable: true),
            .init("Type", item.kind.rawValue.uppercased()),
            .init("HTTP Status", item.httpStatus.map { "\($0) \(HTTPURLResponse.localizedString(forStatusCode: $0))" } ?? "—"),
            .init("Resumable", item.supportsRanges.map { $0 ? "Yes" : "No" } ?? "Unknown"),
            .init("ETag", item.etag ?? "—", selectable: true),
            .init("Last-Modified", item.lastModified ?? "—"),
            .init("MIME Type", item.mimeType ?? "—"),
        ]
    }

    private func fileRows(_ item: DownloadItem) -> [DetailGrid.Row] {
        [
            .init("File Name", item.fileName, selectable: true),
            .init("Destination", item.destinationDirectory, selectable: true),
            .init("Category", viewModel.categoryName),
            .init("Queue", model.queueName(item.queueID)),
            .init("Priority", item.priority.displayName),
            .init("Connections", "\(item.maxConnections) maximum"),
            .init("Speed Limit", item.speedLimit.map { Formatting.speed(Double($0)) } ?? "Unlimited"),
            .init("Retries", "\(item.retryCount)"),
        ]
    }

    private func dateRows(_ item: DownloadItem) -> [DetailGrid.Row] {
        func fmt(_ d: Date?) -> String { d.map { $0.formatted(date: .abbreviated, time: .standard) } ?? "—" }
        return [
            .init("Created", fmt(item.createdAt)),
            .init("Started", fmt(item.startedAt)),
            .init("Completed", fmt(item.completedAt)),
        ]
    }

    /// The post-download check of a program, installer, disk image or archive.
    @ViewBuilder
    private func safetySection(_ item: DownloadItem) -> some View {
        if let report = model.safetyReports.report(for: item.id) {
            VStack(alignment: .leading, spacing: Spacing.s) {
                SectionHeader("Safety Check")
                Label(report.summary, systemImage: Self.safetySymbol(report.verdict))
                    .foregroundStyle(Self.safetyTone(report.verdict).color)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Checked with \(report.checkedWith.isEmpty ? "macOS file type rules" : report.checkedWith.joined(separator: " and ")) \u{00b7} \(report.checkedAt.formatted(date: .abbreviated, time: .shortened))")
                    .font(Typography.caption)
                    .foregroundStyle(Palette.secondaryLabel)
            }
        }
    }

    nonisolated static func safetySymbol(_ verdict: FileSafetyReport.Verdict) -> String {
        switch verdict {
        case .trusted: return "checkmark.shield.fill"
        case .signedNotNotarized: return "exclamationmark.shield"
        case .unsigned: return "exclamationmark.shield.fill"
        case .infected: return "xmark.shield.fill"
        case .notChecked: return "shield"
        }
    }

    nonisolated static func safetyTone(_ verdict: FileSafetyReport.Verdict) -> StatusTone {
        switch verdict {
        case .trusted: return .success
        case .signedNotNotarized, .unsigned: return .warning
        case .infected: return .error
        case .notChecked: return .neutral
        }
    }

    @ViewBuilder
    private func integritySection(_ item: DownloadItem) -> some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            DetailGrid(title: "Integrity", rows: [
                .init("Expected SHA-256", item.expectedSHA256 ?? "—", selectable: true, monospaced: true),
                .init("Actual SHA-256", item.actualSHA256 ?? "—", selectable: true, monospaced: true),
            ])
            if let summary = viewModel.checksumSummary {
                let ok = summary.hasPrefix("Matches")
                Label(summary, systemImage: ok ? "checkmark.shield" : "exclamationmark.shield")
                    .font(Typography.caption)
                    .foregroundStyle(ok ? StatusTone.success.color : StatusTone.warning.color)
            }
        }
    }
}

/// Name, status, progress and live rates.
struct DownloadOverviewSection: View {
    let row: DownloadRow

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            Text(row.item.fileName)
                .font(Typography.sectionTitle)
                .lineLimit(3)
                .textSelection(.enabled)
            StatusBadge(row.status)
            ProgressBar(fraction: row.fraction, tone: row.status.tone, height: 8,
                        accessibilityTitle: "Download progress")
            HStack {
                Text("\(Formatting.bytes(row.downloadedBytes)) of \(Formatting.bytes(row.totalBytes))")
                Spacer()
                Text(Formatting.percent(row.fraction))
            }
            .font(Typography.monoCaption)
            .foregroundStyle(Palette.secondaryLabel)
            HStack(spacing: Spacing.l) {
                SpeedLabel(bytesPerSecond: row.bytesPerSecond)
                Label(Formatting.duration(row.eta), systemImage: "clock")
                    .accessibilityLabel("Time remaining \(Formatting.duration(row.eta))")
                Label("\(row.activeConnections)", systemImage: "point.3.filled.connected.trianglepath.dotted")
                    .accessibilityLabel("\(row.activeConnections) connections")
            }
            .font(Typography.caption)
        }
    }
}

/// Action buttons in the inspector.
struct DownloadActionsSection: View {
    let model: AppModel
    let row: DownloadRow

    var body: some View {
        let status = row.status
        let id = row.id
        VStack(alignment: .leading, spacing: Spacing.s) {
            HStack(spacing: Spacing.s) {
                if status.canPause {
                    Button("Pause") { Task { await model.pauseDownloads([id]) } }
                } else {
                    Button("Resume") { Task { await model.resumeDownloads([id]) } }
                        .disabled(!status.canResume)
                }
                Button("Retry") { Task { await model.retryDownloads([id]) } }
                    .disabled(!status.canRetry)
                Button("Cancel") { Task { await model.cancelDownloads([id]) } }
                    .disabled(status.isFinished)
            }
            HStack(spacing: Spacing.s) {
                Button("Open") { model.openDownload(id) }
                    .disabled(status != .completed)
                Button("Reveal") { model.revealDownload(id) }
                Button("Verify SHA-256") { Task { await model.verifyDownload(id) } }
                    .disabled(status != .completed)
                    .help(status == .completed ? "Compute the SHA-256 of the file" : "Available after the download completes")
            }
        }
        .controlSize(.small)
    }
}

/// Two-column label/value grid with a section title.
struct DetailGrid: View {
    struct Row: Identifiable {
        let id = UUID()
        var label: String
        var value: String
        var selectable = false
        var monospaced = false

        init(_ label: String, _ value: String, selectable: Bool = false, monospaced: Bool = false) {
            self.label = label
            self.value = value
            self.selectable = selectable
            self.monospaced = monospaced
        }
    }

    let title: String
    let rows: [Row]

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            SectionHeader(title)
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: Spacing.m, verticalSpacing: Spacing.xs) {
                ForEach(rows) { row in
                    GridRow {
                        Text(row.label)
                            .font(Typography.caption)
                            .foregroundStyle(Palette.secondaryLabel)
                            .gridColumnAlignment(.trailing)
                        valueText(row)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    @ViewBuilder
    private func valueText(_ row: Row) -> some View {
        let text = Text(row.value)
            .font(row.monospaced ? Typography.monoCaption : Typography.caption)
            .lineLimit(row.selectable ? 4 : 2)
            .truncationMode(.middle)
        if row.selectable {
            text.textSelection(.enabled)
        } else {
            text
        }
    }
}
