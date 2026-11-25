import SwiftUI
import NexusCore

/// Context menu for one or more selected downloads. Items that can't apply to the selection are
/// disabled; unsupported operations say why.
struct DownloadContextMenu: View {
    let model: AppModel
    let ids: [UUID]

    private var rows: [DownloadRow] { ids.compactMap { model.downloads.row($0) } }
    private var single: DownloadRow? { rows.count == 1 ? rows.first : nil }

    var body: some View {
        let rows = self.rows
        let anyPausable = rows.contains { $0.status.canPause }
        let anyResumable = rows.contains { $0.status.canResume }
        let anyRetryable = rows.contains { $0.status.canRetry }
        let anyCancellable = rows.contains { !$0.status.isFinished }
        let anyActive = rows.contains { $0.status.isActive }

        if !rows.isEmpty {
            Button("Open") { if let s = single { model.openDownload(s.id) } }
                .disabled(single?.status != .completed)
            Button("Reveal in Finder") { if let s = single { model.revealDownload(s.id) } }
                .disabled(single == nil)
            Button("Copy URL") { model.copyDownloadURLs(ids) }
            Divider()
            Button("Pause") { Task { await model.pauseDownloads(ids) } }
                .disabled(!anyPausable)
            Button("Resume") { Task { await model.resumeDownloads(ids) } }
                .disabled(!anyResumable)
            Button("Retry") { Task { await model.retryDownloads(ids) } }
                .disabled(!anyRetryable)
            Button("Cancel") { Task { await model.cancelDownloads(ids) } }
                .disabled(!anyCancellable)
            Divider()
            Button("Verify SHA-256") { if let s = single { Task { await model.verifyDownload(s.id) } } }
                .disabled(single?.status != .completed)
            Button("Move…") { Task { await model.chooseFolderAndMove(ids) } }
                .disabled(anyActive)
            Button("Rename…") { if let s = single { model.coordinator.present(.renameDownload(s.id)) } }
                .disabled(single == nil || anyActive)
            categoryMenu
            queueMenu
            priorityMenu
            Button("Speed Limit…") { model.coordinator.present(.downloadSpeedLimit(ids)) }
            Divider()
            Button("Remove") { model.requestRemoveDownloads(ids, deleteFiles: false) }
            Button("Remove and Delete File…", role: .destructive) {
                model.requestRemoveDownloads(ids, deleteFiles: true)
            }
        }
    }

    /// Changing the category of an existing download is not part of the DownloadEngine contract,
    /// so the menu shows the current category and explains the limitation.
    private var categoryMenu: some View {
        Menu("Category") {
            if let s = single {
                let id = DownloadListViewModel.effectiveCategoryID(of: s.item, categories: model.categories)
                Text("Current: \(model.category(id)?.name ?? "Others")")
            }
            Text("Category is chosen when a download is added and can't be changed afterwards.")
        }
    }

    private var queueMenu: some View {
        Menu("Queue") {
            ForEach(model.queues) { queue in
                Button {
                    Task { await model.setDownloadQueue(ids, queueID: queue.id) }
                } label: {
                    if let s = single, (s.item.queueID ?? model.defaultQueueID) == queue.id {
                        Label(queue.name, systemImage: "checkmark")
                    } else {
                        Text(queue.name)
                    }
                }
            }
            if model.queues.isEmpty {
                Text("No queues are available.")
            }
        }
    }

    private var priorityMenu: some View {
        Menu("Priority") {
            ForEach(DownloadPriority.allCases.reversed(), id: \.self) { priority in
                Button {
                    Task { await model.setDownloadPriority(ids, priority) }
                } label: {
                    if single?.item.priority == priority {
                        Label(priority.displayName, systemImage: "checkmark")
                    } else {
                        Text(priority.displayName)
                    }
                }
            }
        }
    }
}

/// Toolbar for the downloads screen.
struct DownloadsToolbar: ToolbarContent {
    let model: AppModel

    var body: some ToolbarContent {
        let ids = Array(model.coordinator.downloadSelection)
        let rows = ids.compactMap { model.downloads.row($0) }
        ToolbarItemGroup(placement: .primaryAction) {
            Button {
                model.coordinator.present(.addDownload(AddDownloadPrefill()))
            } label: {
                Label("New Download", systemImage: "plus")
            }
            .help("Add a download (⌘N)")
            Button {
                Task { await model.pauseDownloads(ids) }
            } label: {
                Label("Pause", systemImage: "pause.fill")
            }
            .disabled(!rows.contains { $0.status.canPause })
            .help("Pause the selected downloads")
            Button {
                Task { await model.resumeDownloads(ids) }
            } label: {
                Label("Resume", systemImage: "play.fill")
            }
            .disabled(!rows.contains { $0.status.canResume })
            .help("Resume the selected downloads")
            Button {
                model.requestRemoveDownloads(ids, deleteFiles: false)
            } label: {
                Label("Remove", systemImage: "trash")
            }
            .disabled(rows.isEmpty)
            .help("Remove the selected downloads from the list (⌘⌫)")
            DownloadFilterMenu(model: model)
            Button {
                model.coordinator.showDownloadInspector.toggle()
            } label: {
                Label("Details", systemImage: "sidebar.right")
            }
            .help("Show or hide details (⌘I)")
        }
    }
}

/// Filter menu (download kinds and queue).
struct DownloadFilterMenu: View {
    let model: AppModel

    var body: some View {
        let list = model.downloadList
        Menu {
            Section("Type") {
                ForEach(DownloadKind.allCases, id: \.self) { kind in
                    Toggle(Self.title(kind), isOn: Binding(get: { list.kinds.contains(kind) },
                                                           set: { _ in list.toggle(kind) }))
                }
            }
            Section("Queue") {
                Picker("Queue", selection: Binding(get: { list.queueFilter }, set: { list.queueFilter = $0 })) {
                    Text("All Queues").tag(Int64?.none)
                    ForEach(model.queues) { q in Text(q.name).tag(Int64?.some(q.id)) }
                }
                .pickerStyle(.inline)
            }
            Divider()
            Button("Clear Filters") { list.clearFilters() }
                .disabled(!list.hasActiveFilters)
        } label: {
            Label("Filter", systemImage: list.hasActiveFilters ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
        }
        .help("Filter downloads")
    }

    static func title(_ kind: DownloadKind) -> String {
        switch kind {
        case .http: return "HTTP / HTTPS"
        case .ftp: return "FTP"
        case .hls: return "HLS Streams"
        case .dash: return "DASH Streams"
        case .site: return "Site Videos"
        }
    }
}
