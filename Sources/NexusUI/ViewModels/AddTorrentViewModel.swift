import Foundation
import Observation
import NexusCore

/// One torrent being prepared in the Add Torrent sheet.
struct TorrentDraft: Identifiable, Hashable {
    let id = UUID()
    var source: TorrentSource
    var displayName: String
    /// Parsed metadata (.torrent files); nil for magnets until metadata arrives.
    var metadata: TorrentMetadataInfo?
    var magnet: MagnetLink?
    var priorities: [Int: TorrentFilePriority] = [:]
    var fileURL: URL?

    var isMagnet: Bool { if case .magnet = source { return true } else { return false } }
    var infoHash: String? { metadata?.canonicalInfoHash ?? magnet?.canonicalInfoHash }
    var tree: [FileTreeNode] { FileTree.build(metadata?.files ?? []) }
}

/// State of the Add Torrent sheet: `.torrent` files and/or a magnet link with preview, file selection
/// and add options.
@MainActor @Observable
final class AddTorrentViewModel {
    let model: AppModel
    var drafts: [TorrentDraft] = []
    var selectedDraftID: UUID?
    var magnetText = ""
    var savePath: String
    var startPaused = false
    var sequential = false
    var selectFilesAfterMetadata: Bool
    var isLoading = false
    var isSubmitting = false
    /// Per-source problems (unreadable file, invalid magnet, duplicate…).
    var problems: [String] = []

    /// Largest .torrent file accepted (bytes).
    static let maxTorrentFileSize = 32 << 20

    init(model: AppModel, prefill: AddTorrentPrefill) {
        self.model = model
        let s = model.settings
        let configured = s.torrents.defaultSavePath.isEmpty ? s.general.defaultDownloadDirectory : s.torrents.defaultSavePath
        self.savePath = configured.isEmpty ? AppPaths.defaultDownloadsDirectory.path : configured
        self.selectFilesAfterMetadata = s.torrents.askForFileSelection
        self.magnetText = prefill.magnet ?? ""
        self.pendingFiles = prefill.files
    }

    @ObservationIgnored private var pendingFiles: [URL]

    var selectedDraft: TorrentDraft? {
        drafts.first { $0.id == selectedDraftID } ?? drafts.first
    }

    var hasMagnet: Bool { drafts.contains(where: \.isMagnet) }
    var canSubmit: Bool { !drafts.isEmpty && !isSubmitting && !isLoading }

    /// Loads prefilled files and magnet text.
    func loadPrefill() async {
        let files = pendingFiles
        pendingFiles = []
        if !files.isEmpty { await addFiles(files) }
        if !magnetText.isEmpty { parseMagnetText() }
    }

    /// Reads and inspects `.torrent` files (off the main thread).
    func addFiles(_ urls: [URL]) async {
        isLoading = true
        defer { isLoading = false }
        let engine = model.services.torrents
        for url in urls {
            do {
                let limit = Self.maxTorrentFileSize
                let (data, info) = try await Task.detached(priority: .userInitiated) { () throws -> (Data, TorrentMetadataInfo) in
                    let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
                    let size = (attrs[.size] as? NSNumber)?.intValue ?? 0
                    guard size <= limit else { throw NexusError.invalidTorrent("file is larger than 32 MB") }
                    let data = try Data(contentsOf: url)
                    return (data, try engine.inspectTorrent(data))
                }.value
                guard !drafts.contains(where: { $0.infoHash == info.canonicalInfoHash }) else { continue }
                let draft = TorrentDraft(source: .torrentFile(data), displayName: info.name, metadata: info,
                                         priorities: Dictionary(uniqueKeysWithValues: info.files.map { ($0.index, $0.priority) }),
                                         fileURL: url)
                drafts.append(draft)
                if selectedDraftID == nil { selectedDraftID = draft.id }
            } catch {
                problems.append("\(url.lastPathComponent): \(NexusError.wrap(error).errorDescription ?? error.localizedDescription)")
                NexusLog.ui.error("Inspecting torrent failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// Parses the magnet text field (one magnet per line) into drafts.
    func parseMagnetText() {
        let lines = magnetText.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        drafts.removeAll(where: \.isMagnet)
        problems.removeAll { $0.hasPrefix("Magnet") }
        for line in lines {
            do {
                let link = try model.services.torrents.parseMagnet(line)
                guard !drafts.contains(where: { $0.infoHash == link.canonicalInfoHash }) else { continue }
                let name = link.displayName ?? link.canonicalInfoHash ?? "Magnet link"
                drafts.append(TorrentDraft(source: .magnet(line), displayName: name, metadata: nil, magnet: link))
            } catch {
                problems.append("Magnet: \(NexusError.wrap(error).errorDescription ?? error.localizedDescription)")
            }
        }
        if selectedDraft == nil || !drafts.contains(where: { $0.id == selectedDraftID }) {
            selectedDraftID = drafts.first?.id
        }
    }

    func removeDraft(_ id: UUID) {
        drafts.removeAll { $0.id == id }
        if selectedDraftID == id { selectedDraftID = drafts.first?.id }
    }

    func toggle(_ node: FileTreeNode, in draftID: UUID) {
        guard let i = drafts.firstIndex(where: { $0.id == draftID }) else { return }
        drafts[i].priorities = FileTree.toggling(node, in: drafts[i].priorities)
    }

    func setPriority(_ priority: TorrentFilePriority, for node: FileTreeNode, in draftID: UUID) {
        guard let i = drafts.firstIndex(where: { $0.id == draftID }) else { return }
        drafts[i].priorities = FileTree.setting(node.fileIndices, to: priority, in: drafts[i].priorities)
    }

    func selectAll(_ selected: Bool, in draftID: UUID) {
        guard let i = drafts.firstIndex(where: { $0.id == draftID }), let files = drafts[i].metadata?.files else { return }
        drafts[i].priorities = FileTree.setting(files.map(\.index), to: selected ? .normal : .skip, in: drafts[i].priorities)
    }

    /// Builds the engine request for a draft.
    func request(for draft: TorrentDraft) -> AddTorrentRequest {
        AddTorrentRequest(source: draft.source,
                          savePath: savePath,
                          filePriorities: draft.metadata == nil ? [:] : draft.priorities,
                          startPaused: startPaused,
                          sequential: sequential,
                          selectFilesAfterMetadata: draft.isMagnet && draft.metadata == nil && selectFilesAfterMetadata)
    }

    /// Adds every draft. Returns true when all were added (the sheet then closes).
    func submit() async -> Bool {
        guard canSubmit else { return false }
        isSubmitting = true
        defer { isSubmitting = false }
        problems.removeAll()
        var remaining: [TorrentDraft] = []
        for draft in drafts {
            let request = request(for: draft)
            do {
                let item = try await model.services.torrents.add(request)
                model.torrents.upsert(item)
                if request.selectFilesAfterMetadata {
                    if item.hasMetadata, let info = await model.services.torrents.metadata(item.id) {
                        model.coordinator.present(.torrentFileSelection(torrentID: item.id, metadata: info))
                    } else {
                        model.awaitingMetadataSelection.insert(item.id)
                    }
                }
            } catch let error as NexusError {
                if case .duplicate = error {
                    problems.append("\(draft.displayName) is already in your torrents.")
                } else {
                    problems.append("\(draft.displayName): \(error.errorDescription ?? "failed")")
                    model.coordinator.report(error, context: "Add torrent")
                }
                remaining.append(draft)
            } catch {
                problems.append("\(draft.displayName): \(error.localizedDescription)")
                model.coordinator.report(error, context: "Add torrent")
                remaining.append(draft)
            }
        }
        drafts = remaining
        selectedDraftID = remaining.first?.id
        return remaining.isEmpty
    }
}
