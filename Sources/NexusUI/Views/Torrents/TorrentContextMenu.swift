import SwiftUI
import NexusCore

/// Context menu for selected torrents.
struct TorrentContextMenu: View {
    let model: AppModel
    let ids: [UUID]

    var body: some View {
        let rows = ids.compactMap { model.torrents.row($0) }
        let single = rows.count == 1 ? rows.first : nil
        if !rows.isEmpty {
            Button("Resume") { Task { await model.resumeTorrents(ids) } }
            Button("Pause") { Task { await model.pauseTorrents(ids) } }
            Button("Stop") { Task { await model.stopTorrents(ids) } }
                .help("Pause and exclude from automatic queueing until resumed")
            Divider()
            Button("Force Recheck") { Task { await model.recheckTorrents(ids) } }
            Button("Force Reannounce") { Task { await model.reannounceTorrents(ids) } }
            Toggle("Sequential Download", isOn: Binding(
                get: { !rows.isEmpty && rows.allSatisfy(\.item.isSequential) },
                set: { enabled in Task { await model.setSequential(ids, enabled: enabled) } }))
            Menu("Priority") {
                ForEach(TorrentPriority.allCases.reversed(), id: \.self) { p in
                    Button {
                        Task { await model.setTorrentPriority(ids, download: p, upload: p) }
                    } label: {
                        if single?.item.downloadPriority == p {
                            Label(p.displayName, systemImage: "checkmark")
                        } else {
                            Text(p.displayName)
                        }
                    }
                }
            }
            Button("Limits…") { if let s = single { model.coordinator.present(.torrentLimits(s.id)) } }
                .disabled(single == nil)
            Button("Seeding Policy…") { if let s = single { model.coordinator.present(.seedingPolicy(s.id)) } }
                .disabled(single == nil)
            Divider()
            Button("Copy Magnet Link") { model.copyMagnets(ids) }
            Button("Reveal in Finder") { if let s = single { model.revealTorrent(s.id) } }
                .disabled(single == nil)
            Divider()
            Button("Remove") { model.requestRemoveTorrents(ids, deleteFiles: false) }
            Button("Remove and Delete Files…", role: .destructive) {
                model.requestRemoveTorrents(ids, deleteFiles: true)
            }
        }
    }
}
