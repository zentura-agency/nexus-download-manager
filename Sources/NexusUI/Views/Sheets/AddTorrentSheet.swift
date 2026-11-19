import SwiftUI
import UniformTypeIdentifiers
import NexusCore

/// Add Torrent sheet: `.torrent` files and/or magnet links, preview, file selection and options.
struct AddTorrentSheet: View {
    let model: AppModel
    @ViewState private var vm: AddTorrentViewModel
    @Environment(\.dismiss) private var systemDismiss
    @Environment(\.promptClose) private var promptClose
    private func dismiss() { if let promptClose { promptClose() } else { systemDismiss() } }

    init(model: AppModel, prefill: AddTorrentPrefill) {
        self.model = model
        _vm = ViewState(initialValue: AddTorrentViewModel(model: model, prefill: prefill))
    }

    var body: some View {
        SheetScaffold(title: "Add Torrent", width: 720) {
            VStack(alignment: .leading, spacing: Spacing.m) {
                HStack {
                    Button {
                        Task {
                            let urls = await SystemActions.chooseFiles(title: "Open Torrent", types: [.torrentFile], multiple: true)
                            await vm.addFiles(urls)
                        }
                    } label: {
                        Label("Choose .torrent Files…", systemImage: "doc.badge.plus")
                    }
                    if vm.isLoading { ProgressView().controlSize(.small) }
                    Spacer()
                }
                HStack {
                    TextField("Magnet link", text: $vm.magnetText, prompt: Text("magnet:?xt=urn:btih:…"))
                        .font(Typography.mono)
                        .onSubmit { vm.parseMagnetText() }
                    Button("Preview") { vm.parseMagnetText() }
                        .disabled(vm.magnetText.isEmpty)
                }
                ProblemList(problems: vm.problems)
                if vm.drafts.isEmpty {
                    EmptyStateView("Nothing to Add", systemImage: "point.3.connected.trianglepath.dotted",
                                   message: "Choose .torrent files or paste a magnet link.")
                        .frame(height: 220)
                } else {
                    HStack(alignment: .top, spacing: Spacing.m) {
                        if vm.drafts.count > 1 {
                            List(vm.drafts, selection: $vm.selectedDraftID) { draft in
                                Text(draft.displayName).lineLimit(1).tag(draft.id)
                            }
                            .frame(width: 180, height: 260)
                        }
                        if let draft = vm.selectedDraft {
                            TorrentDraftPreview(vm: vm, draft: draft)
                                .frame(height: 260)
                        }
                    }
                }
                optionsForm
            }
        } footer: {
            Spacer()
            Button("Cancel", role: .cancel) { dismiss() }
                .keyboardShortcut(.cancelAction)
            Button(vm.drafts.count > 1 ? "Add \(vm.drafts.count) Torrents" : "Add") {
                Task { if await vm.submit() { dismiss() } }
            }
            .keyboardShortcut(.defaultAction)
            .disabled(!vm.canSubmit)
        }
        .task { await vm.loadPrefill() }
    }

    private var optionsForm: some View {
        Form {
            HStack {
                LabeledContent("Save to") {
                    Text(vm.savePath).lineLimit(1).truncationMode(.middle).foregroundStyle(Palette.dialogSecondaryText)
                }
                Button("Choose…") {
                    Task {
                        if let url = await SystemActions.chooseDirectory(title: "Save Torrent To", startingAt: vm.savePath) {
                            vm.savePath = url.path
                        }
                    }
                }
            }
            Toggle("Start paused", isOn: $vm.startPaused)
            Toggle("Download sequentially", isOn: $vm.sequential)
            Toggle("Select files after metadata arrives", isOn: $vm.selectFilesAfterMetadata)
                .disabled(!vm.hasMagnet)
                .help(vm.hasMagnet ? "Fetch metadata first, then choose which files to download"
                                   : "Applies to magnet links, whose file list isn't known yet")
        }
        .formStyle(.grouped)
        .frame(height: 190)
    }
}

/// Preview of one draft (name, size, hash, private flag and file tree).
struct TorrentDraftPreview: View {
    let vm: AddTorrentViewModel
    let draft: TorrentDraft

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            HStack {
                Text(draft.displayName).font(Typography.sectionTitle).lineLimit(1).truncationMode(.middle)
                Spacer()
                Button("Remove") { vm.removeDraft(draft.id) }.controlSize(.small)
            }
            HStack(spacing: Spacing.l) {
                if let info = draft.metadata {
                    Text("\(Formatting.bytes(FileTree.selectedSize(info.files, priorities: draft.priorities))) of \(Formatting.bytes(info.totalSize)) selected")
                    Text("\(info.files.filter { !$0.isPadFile }.count) files")
                    if info.isPrivate { Label("Private", systemImage: "lock") }
                } else {
                    Text(draft.magnet?.exactLength.map { Formatting.bytes($0) } ?? "Size unknown until metadata arrives")
                    if let trackers = draft.magnet?.trackers.count { Text("\(trackers) trackers") }
                }
            }
            .font(Typography.caption)
            .foregroundStyle(Palette.dialogSecondaryText)
            if let hash = draft.infoHash {
                Text(hash).font(Typography.monoCaption).textSelection(.enabled).foregroundStyle(Palette.dialogSecondaryText)
            }
            if draft.metadata != nil {
                HStack {
                    Button("Select All") { vm.selectAll(true, in: draft.id) }
                    Button("Select None") { vm.selectAll(false, in: draft.id) }
                }
                .controlSize(.small)
                FileSelectionList(tree: draft.tree, priorities: draft.priorities,
                                  onToggle: { vm.toggle($0, in: draft.id) },
                                  onPriority: { node, p in vm.setPriority(p, for: node, in: draft.id) })
            } else {
                Text("The file list becomes available once peers send the torrent's metadata.")
                    .font(Typography.caption)
                    .foregroundStyle(Palette.dialogSecondaryText)
                Spacer()
            }
        }
    }
}

/// File tree with tri-state checkboxes and per-file priority.
struct FileSelectionList: View {
    let tree: [FileTreeNode]
    let priorities: [Int: TorrentFilePriority]
    let onToggle: @MainActor (FileTreeNode) -> Void
    let onPriority: @MainActor @Sendable (FileTreeNode, TorrentFilePriority) -> Void

    var body: some View {
        List(tree, children: \.children) { node in
            HStack(spacing: Spacing.s) {
                let state = FileTree.checkState(of: node, priorities: priorities)
                Button {
                    onToggle(node)
                } label: {
                    Image(systemName: state == .on ? "checkmark.square.fill" : state == .mixed ? "minus.square.fill" : "square")
                        .foregroundStyle(state == .off ? Palette.dialogSecondaryText : Palette.accent)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(node.name)
                .accessibilityValue(state == .on ? "Selected" : state == .mixed ? "Partially selected" : "Not selected")
                .accessibilityAddTraits(.isButton)
                Label(node.name, systemImage: node.isFolder ? "folder" : "doc")
                    .lineLimit(1).truncationMode(.middle)
                Spacer()
                Text(Formatting.bytes(node.size)).font(Typography.monoCaption).foregroundStyle(Palette.dialogSecondaryText)
                Picker("Priority", selection: Binding(
                    get: { FileTree.uniformPriority(of: node, priorities: priorities) ?? .normal },
                    set: { onPriority(node, $0) })) {
                    ForEach(TorrentFilePriority.allCases, id: \.self) { Text($0.displayName).tag($0) }
                }
                .labelsHidden()
                .frame(width: 130)
                .accessibilityLabel("Priority for \(node.name)")
            }
        }
        .listStyle(.bordered)
    }
}

/// Shown when a magnet's metadata arrives and the user asked to choose files.
struct TorrentFileSelectionSheet: View {
    let model: AppModel
    let torrentID: UUID
    let metadata: TorrentMetadataInfo
    @ViewState private var priorities: [Int: TorrentFilePriority]
    @ViewState private var isSaving = false
    @Environment(\.dismiss) private var systemDismiss
    @Environment(\.promptClose) private var promptClose
    private func dismiss() { if let promptClose { promptClose() } else { systemDismiss() } }

    init(model: AppModel, torrentID: UUID, metadata: TorrentMetadataInfo) {
        self.model = model
        self.torrentID = torrentID
        self.metadata = metadata
        _priorities = ViewState(initialValue: Dictionary(metadata.files.map { ($0.index, TorrentFilePriority.normal) },
                                                         uniquingKeysWith: { a, _ in a }))
    }

    var body: some View {
        let tree = FileTree.build(metadata.files)
        SheetScaffold(title: "Choose Files", width: 640) {
            VStack(alignment: .leading, spacing: Spacing.s) {
                Text(metadata.name).font(Typography.sectionTitle).lineLimit(1)
                Text("\(Formatting.bytes(FileTree.selectedSize(metadata.files, priorities: priorities))) of \(Formatting.bytes(metadata.totalSize)) selected")
                    .font(Typography.caption)
                    .foregroundStyle(Palette.dialogSecondaryText)
                HStack {
                    Button("Select All") { priorities = FileTree.setting(metadata.files.map(\.index), to: .normal, in: priorities) }
                    Button("Select None") { priorities = FileTree.setting(metadata.files.map(\.index), to: .skip, in: priorities) }
                }
                .controlSize(.small)
                FileSelectionList(tree: tree, priorities: priorities,
                                  onToggle: { priorities = FileTree.toggling($0, in: priorities) },
                                  onPriority: { node, p in priorities = FileTree.setting(node.fileIndices, to: p, in: priorities) })
                    .frame(height: 300)
            }
        } footer: {
            Spacer()
            Button("Later", role: .cancel) { dismiss() }
                .keyboardShortcut(.cancelAction)
                .help("Keep the torrent without downloading files; choose files later in the Files tab")
            Button("Download Selected") {
                isSaving = true
                Task {
                    let ok = await model.setFilePriorities(torrentID, priorities: priorities)
                    isSaving = false
                    if ok { dismiss() }
                }
            }
            .keyboardShortcut(.defaultAction)
            .disabled(isSaving || FileTree.selectedSize(metadata.files, priorities: priorities) == 0)
        }
    }
}
