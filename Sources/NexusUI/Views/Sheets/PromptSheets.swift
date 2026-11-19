import SwiftUI
import NexusCore

/// Rename a download.
struct RenameSheet: View {
    let model: AppModel
    let downloadID: UUID
    @ViewState private var name: String
    @Environment(\.dismiss) private var systemDismiss
    @Environment(\.promptClose) private var promptClose
    private func dismiss() { if let promptClose { promptClose() } else { systemDismiss() } }

    init(model: AppModel, downloadID: UUID) {
        self.model = model
        self.downloadID = downloadID
        _name = ViewState(initialValue: model.downloads.row(downloadID)?.item.fileName ?? "")
    }

    var body: some View {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        SheetScaffold(title: "Rename Download", width: 440) {
            TextField("File name", text: $name)
                .textFieldStyle(.roundedBorder)
            if !trimmed.isEmpty, FilenameSanitizer.sanitize(trimmed) != trimmed {
                Text("Will be saved as “\(FilenameSanitizer.sanitize(trimmed))”.")
                    .font(Typography.caption)
                    .foregroundStyle(Palette.dialogSecondaryText)
            }
        } footer: {
            Spacer()
            Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
            Button("Rename") {
                Task { if await model.renameDownload(downloadID, to: trimmed) { dismiss() } }
            }
            .keyboardShortcut(.defaultAction)
            .disabled(trimmed.isEmpty)
        }
    }
}

/// Per-download speed limit.
struct SpeedLimitSheet: View {
    let model: AppModel
    let ids: [UUID]
    @ViewState private var unlimited: Bool
    @ViewState private var text: String
    @Environment(\.dismiss) private var systemDismiss
    @Environment(\.promptClose) private var promptClose
    private func dismiss() { if let promptClose { promptClose() } else { systemDismiss() } }

    init(model: AppModel, ids: [UUID]) {
        self.model = model
        self.ids = ids
        let current = ids.count == 1 ? model.downloads.row(ids[0])?.item.speedLimit : nil
        _unlimited = ViewState(initialValue: current == nil)
        _text = ViewState(initialValue: current.map { EditableByteCount.text(for: $0) } ?? "1 MB")
    }

    var body: some View {
        let parsed = Formatting.parseByteCount(text)
        let valid = unlimited || (parsed ?? 0) > 0
        SheetScaffold(title: ids.count == 1 ? "Speed Limit" : "Speed Limit for \(ids.count) Downloads", width: 420) {
            Form {
                Toggle("Unlimited", isOn: $unlimited)
                TextField("Limit per second", text: $text, prompt: Text("e.g. 500 KB or 2 MB"))
                    .disabled(unlimited)
                if !unlimited, !valid {
                    Text("Enter a size such as “500 KB” or “2 MB”.")
                        .font(Typography.caption)
                        .foregroundStyle(StatusTone.error.color)
                }
            }
            .formStyle(.grouped)
            .frame(height: 140)
        } footer: {
            Spacer()
            Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
            Button("Apply") {
                Task {
                    if await model.setDownloadSpeedLimit(ids, bytesPerSecond: unlimited ? nil : parsed) { dismiss() }
                }
            }
            .keyboardShortcut(.defaultAction)
            .disabled(!valid)
        }
    }
}

/// Per-torrent bandwidth and connection limits.
struct TorrentLimitsSheet: View {
    let model: AppModel
    let torrentID: UUID
    @ViewState private var downText: String
    @ViewState private var upText: String
    @ViewState private var maxConnections: Int
    @Environment(\.dismiss) private var systemDismiss
    @Environment(\.promptClose) private var promptClose
    private func dismiss() { if let promptClose { promptClose() } else { systemDismiss() } }

    init(model: AppModel, torrentID: UUID) {
        self.model = model
        self.torrentID = torrentID
        let item = model.torrents.row(torrentID)?.item
        _downText = ViewState(initialValue: (item?.downloadLimit ?? 0) > 0 ? EditableByteCount.text(for: item?.downloadLimit ?? 0) : "")
        _upText = ViewState(initialValue: (item?.uploadLimit ?? 0) > 0 ? EditableByteCount.text(for: item?.uploadLimit ?? 0) : "")
        _maxConnections = ViewState(initialValue: item?.maxConnections ?? 0)
    }

    private func parse(_ text: String) -> Int64? {
        let t = text.trimmingCharacters(in: .whitespaces)
        return t.isEmpty ? 0 : Formatting.parseByteCount(t)
    }

    var body: some View {
        let down = parse(downText)
        let up = parse(upText)
        SheetScaffold(title: "Torrent Limits", width: 440) {
            Form {
                TextField("Download limit", text: $downText, prompt: Text("Unlimited"))
                TextField("Upload limit", text: $upText, prompt: Text("Unlimited"))
                Stepper(value: $maxConnections, in: 0...1000, step: 10) {
                    LabeledContent("Max connections", value: maxConnections == 0 ? "Global default" : "\(maxConnections)")
                }
                if down == nil || up == nil {
                    Text("Limits must look like “500 KB” or “2 MB”; leave empty for unlimited.")
                        .font(Typography.caption)
                        .foregroundStyle(StatusTone.error.color)
                }
            }
            .formStyle(.grouped)
            .frame(height: 180)
        } footer: {
            Spacer()
            Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
            Button("Apply") {
                Task {
                    if await model.setTorrentLimits(torrentID, download: down ?? 0, upload: up ?? 0,
                                                    maxConnections: maxConnections) { dismiss() }
                }
            }
            .keyboardShortcut(.defaultAction)
            .disabled(down == nil || up == nil)
        }
    }
}

/// Seeding policy editor.
struct SeedingPolicySheet: View {
    enum Mode: String, CaseIterable, Identifiable {
        case global, unlimited, custom, none
        var id: String { rawValue }
        var title: String {
            switch self {
            case .global: return "Use global limits"
            case .unlimited: return "Seed indefinitely"
            case .custom: return "Custom limits"
            case .none: return "Don't seed"
            }
        }
    }

    let model: AppModel
    let torrentID: UUID
    @ViewState private var mode: Mode
    @ViewState private var useRatio: Bool
    @ViewState private var ratio: Double
    @ViewState private var useMinutes: Bool
    @ViewState private var minutes: Int
    @Environment(\.dismiss) private var systemDismiss
    @Environment(\.promptClose) private var promptClose
    private func dismiss() { if let promptClose { promptClose() } else { systemDismiss() } }

    init(model: AppModel, torrentID: UUID) {
        self.model = model
        self.torrentID = torrentID
        let policy = model.torrents.row(torrentID)?.item.seedingPolicy ?? .useGlobal
        var mode = Mode.global, useRatio = true, ratio = 1.0, useMinutes = false, minutes = 1440
        switch policy {
        case .useGlobal: mode = .global
        case .unlimited: mode = .unlimited
        case .noSeeding: mode = .none
        case .custom(let r, let m):
            mode = .custom
            useRatio = r != nil
            ratio = r ?? 1
            useMinutes = m != nil
            minutes = m ?? 1440
        }
        _mode = ViewState(initialValue: mode)
        _useRatio = ViewState(initialValue: useRatio)
        _ratio = ViewState(initialValue: ratio)
        _useMinutes = ViewState(initialValue: useMinutes)
        _minutes = ViewState(initialValue: minutes)
    }

    private var policy: SeedingPolicy {
        switch mode {
        case .global: return .useGlobal
        case .unlimited: return .unlimited
        case .none: return .noSeeding
        case .custom: return .custom(ratio: useRatio ? max(0, ratio) : nil, minutes: useMinutes ? max(1, minutes) : nil)
        }
    }

    var body: some View {
        SheetScaffold(title: "Seeding Policy", width: 440) {
            Form {
                Picker("When complete", selection: $mode) {
                    ForEach(Mode.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.radioGroup)
                if mode == .custom {
                    Toggle("Stop at ratio", isOn: $useRatio)
                    TextField("Ratio", value: $ratio, format: .number.precision(.fractionLength(0...2)))
                        .disabled(!useRatio)
                    Toggle("Stop after seeding time", isOn: $useMinutes)
                    Stepper(value: $minutes, in: 1...525_600, step: 30) {
                        LabeledContent("Minutes", value: "\(minutes)")
                    }
                    .disabled(!useMinutes)
                }
            }
            .formStyle(.grouped)
            .frame(height: mode == .custom ? 300 : 170)
        } footer: {
            Spacer()
            Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
            Button("Apply") {
                Task { if await model.setSeedingPolicy(torrentID, policy: policy) { dismiss() } }
            }
            .keyboardShortcut(.defaultAction)
        }
    }
}

/// Adds tracker URLs (one per line) to a public torrent.
struct AddTrackersSheet: View {
    let model: AppModel
    let torrentID: UUID
    @ViewState private var text = ""
    @Environment(\.dismiss) private var systemDismiss
    @Environment(\.promptClose) private var promptClose
    private func dismiss() { if let promptClose { promptClose() } else { systemDismiss() } }

    var body: some View {
        let urls = SettingsViewModel.parseList(text)
        let invalid = urls.filter { url in
            guard let u = URL(string: url), let scheme = u.scheme?.lowercased() else { return true }
            return !["http", "https", "udp", "wss"].contains(scheme)
        }
        SheetScaffold(title: "Add Trackers", width: 520) {
            VStack(alignment: .leading, spacing: Spacing.s) {
                Text("One tracker URL per line (udp://, http://, https://).")
                    .font(Typography.caption)
                    .foregroundStyle(Palette.dialogSecondaryText)
                TextEditor(text: $text)
                    .font(Typography.mono)
                    .frame(height: 140)
                    .overlay(RoundedRectangle(cornerRadius: Radius.s).strokeBorder(Palette.separator))
                    .accessibilityLabel("Tracker URLs")
                ProblemList(problems: invalid.map { "Not a tracker URL: \($0)" })
            }
        } footer: {
            Spacer()
            Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
            Button("Add") {
                Task { if await model.addTrackers(torrentID, urls: urls) { dismiss() } }
            }
            .keyboardShortcut(.defaultAction)
            .disabled(urls.isEmpty || !invalid.isEmpty)
        }
    }
}
