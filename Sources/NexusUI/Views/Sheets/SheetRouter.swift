import SwiftUI
import NexusCore

/// Builds the view for an ``ActiveSheet``.
struct SheetRouter: View {
    let model: AppModel
    let sheet: ActiveSheet

    var body: some View {
        switch sheet {
        case .addDownload(let prefill):
            AddDownloadSheet(model: model, prefill: prefill)
        case .batchAdd(let text):
            BatchAddSheet(model: model, text: text)
        case .media(let candidate):
            MediaSheet(model: model, candidate: candidate)
        case .addTorrent(let prefill):
            AddTorrentSheet(model: model, prefill: prefill)
        case .torrentFileSelection(let id, let metadata):
            TorrentFileSelectionSheet(model: model, torrentID: id, metadata: metadata)
        case .renameDownload(let id):
            RenameSheet(model: model, downloadID: id)
        case .downloadSpeedLimit(let ids):
            SpeedLimitSheet(model: model, ids: ids)
        case .torrentLimits(let id):
            TorrentLimitsSheet(model: model, torrentID: id)
        case .seedingPolicy(let id):
            SeedingPolicySheet(model: model, torrentID: id)
        case .addTrackers(let id):
            AddTrackersSheet(model: model, torrentID: id)
        case .categoryEditor(let category):
            CategoryEditorSheet(model: model, category: category)
        case .queueEditor(let queue):
            QueueEditorSheet(model: model, queue: queue)
        case .scheduleEditor(let schedule):
            ScheduleEditorSheet(model: model, schedule: schedule)
        }
    }
}

/// Standard sheet layout: title, scrollable content and a footer with Cancel / primary buttons.
struct SheetScaffold<Content: View, Footer: View>: View {
    let title: String
    var width: CGFloat = 520
    @ViewBuilder var content: () -> Content
    @ViewBuilder var footer: () -> Footer

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(Typography.screenTitle)
                .accessibilityAddTraits(.isHeader)
                .padding([.horizontal, .top], Spacing.xl)
                .padding(.bottom, Spacing.m)
            content()
                .padding(.horizontal, Spacing.xl)
            Divider().padding(.top, Spacing.m)
            HStack(spacing: Spacing.s) {
                footer()
            }
            .padding(.horizontal, Spacing.xl)
            .padding(.vertical, Spacing.m)
        }
        .frame(width: width)
        .background(Palette.windowBackground)
    }
}

/// Bulleted list of validation problems.
struct ProblemList: View {
    let problems: [String]

    var body: some View {
        if !problems.isEmpty {
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                ForEach(problems, id: \.self) { p in
                    Label(p, systemImage: "exclamationmark.circle")
                        .font(Typography.caption)
                        .foregroundStyle(StatusTone.error.color)
                }
            }
            .accessibilityElement(children: .combine)
        }
    }
}
