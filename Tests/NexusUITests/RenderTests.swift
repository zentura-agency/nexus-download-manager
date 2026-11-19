import Testing
import SwiftUI
@testable import NexusCore
@testable import NexusUI

extension StatefulUITests {
    /// Renders key views offscreen in light and dark appearance and checks that each render has
    /// content and that dark mode is clearly darker (semantic colors adapt).
    @Suite("Rendering in light and dark appearance")
    @MainActor
    struct RenderTests {
        static let downloads: [DownloadItem] = [
            Fixtures.download("ubuntu-24.04-desktop-amd64.iso", status: .downloading, total: 6_000_000_000, downloaded: 2_400_000_000),
            Fixtures.download("Holiday Video.mkv", status: .completed, total: 900_000_000, downloaded: 900_000_000, minutesAgo: 30),
            Fixtures.download("podcast-episode-42.mp3", status: .paused, total: 80_000_000, downloaded: 20_000_000, minutesAgo: 60),
            Fixtures.download("annual-report.pdf", status: .failed, total: nil, minutesAgo: 90),
            Fixtures.download("Xcode.dmg", status: .queued, total: 3_000_000_000, minutesAgo: 120),
        ]
        static let torrent = Fixtures.torrent("Debian 12 DVD", state: .downloading, progress: 0.42)

        private func environment() async -> (TestEnvironment, AppModel) {
            let env = TestEnvironment.make(downloads: Self.downloads, torrents: [Self.torrent,
                                                                                 Fixtures.torrent("Arch Linux", state: .seeding, progress: 1)],
                                           history: [HistoryEntry(kind: .completed, title: "Holiday Video.mkv", bytes: 900_000_000),
                                                     HistoryEntry(kind: .failed, title: "annual-report.pdf", detail: "HTTP 404")],
                                           inspectResult: Fixtures.metadata)
            await env.torrents.setDetails(files: Fixtures.metadata.files, peers: Fixtures.peers, trackers: Fixtures.trackers)
            let model = await env.startedModel()
            if let running = Self.downloads.first {
                model.downloads.apply([Fixtures.snapshot(for: running, downloaded: 2_400_000_000, speed: 8_500_000)])
            }
            model.torrents.apply([Fixtures.stats(for: Self.torrent, down: 1_200_000, up: 300_000)])
            for i in 0..<30 { model.speedHistory.append(download: Double(i * 100_000), upload: Double(i * 20_000)) }
            return (env, model)
        }

        private func check(_ label: String, _ view: some View, size: CGSize = CGSize(width: 1100, height: 720)) async -> (Renderer.Result, Renderer.Result)? {
            guard let (light, dark) = await Renderer.renderBoth(view, size: size) else {
                Issue.record("\(label): rendering produced no bitmap")
                return nil
            }
            #expect(light.rep.pixelsWide > 0 && light.rep.pixelsHigh > 0, "\(label) light bitmap is empty")
            #expect(light.distinctColors > 3, "\(label): light render has no visible content (\(light.distinctColors) colors)")
            #expect(dark.distinctColors > 3, "\(label): dark render has no visible content (\(dark.distinctColors) colors)")
            #expect(dark.luminance < light.luminance - 0.2,
                    "\(label): dark luminance \(dark.luminance) should be clearly below light \(light.luminance)")
            return (light, dark)
        }

        @Test("Main window renders for each sidebar selection",
              arguments: [SidebarItem.dashboard, .downloads(.all), .downloads(.completed), .category(CategoryClassifier.videosID),
                          .torrents(.all), .scheduler, .statistics, .browserIntegration, .manageCategories])
        func mainView(selection: SidebarItem) async {
            let (_, model) = await environment()
            defer { model.stop() }
            model.coordinator.selection = selection
            _ = await check("MainView \(selection)", MainView(model: model))
        }

        @Test("Sidebar navigation changes the detail content")
        func navigationChangesDetail() async {
            let (_, model) = await environment()
            defer { model.stop() }
            model.coordinator.selection = .dashboard
            let dashboard = await Renderer.render(MainView(model: model), dark: false)
            model.coordinator.selection = .downloads(.all)
            let downloads = await Renderer.render(MainView(model: model), dark: false)
            model.coordinator.selection = .statistics
            let statistics = await Renderer.render(MainView(model: model), dark: false)
            #expect(dashboard != nil && downloads != nil && statistics != nil)
            #expect(dashboard?.fingerprint != downloads?.fingerprint)
            #expect(downloads?.fingerprint != statistics?.fingerprint)
        }

        @Test("Dashboard renders metrics, chart and recent activity")
        func dashboard() async {
            let (_, model) = await environment()
            defer { model.stop() }
            _ = await check("Dashboard", NavigationStack { DashboardView(model: model) })
        }

        @Test("Downloads table renders rows and the inspector")
        func downloadsTable() async {
            let (_, model) = await environment()
            defer { model.stop() }
            model.coordinator.downloadSelection = [Self.downloads[0].id]
            model.coordinator.showDownloadInspector = true
            _ = await check("Downloads", NavigationStack { DownloadsScreen(model: model, scope: .status(.all)) })
            _ = await check("Download details", DownloadDetailView(model: model, downloadID: Self.downloads[0].id)
                .background(Palette.windowBackground), size: CGSize(width: 360, height: 900))
        }

        @Test("Torrent detail tabs render", arguments: TorrentDetailTab.allCases)
        func torrentTabs(tab: TorrentDetailTab) async {
            let (_, model) = await environment()
            defer { model.stop() }
            _ = await check("Torrent \(tab)", TorrentDetailView(model: model, torrentID: Self.torrent.id, initialTab: tab),
                            size: CGSize(width: 1000, height: 420))
        }

        @Test("Settings tabs render", arguments: SettingsTab.allCases)
        func settingsTabs(tab: SettingsTab) async {
            let (_, model) = await environment()
            defer { model.stop() }
            _ = await check("Settings \(tab)", SettingsView(model: model, initialTab: tab), size: CGSize(width: 620, height: 560))
        }

        @Test("Sheets render")
        func sheets() async {
            let (_, model) = await environment()
            defer { model.stop() }
            _ = await check("Add Download", AddDownloadSheet(model: model, prefill: AddDownloadPrefill(url: "https://example.com/file.zip")),
                            size: CGSize(width: 560, height: 640))
            _ = await check("Batch", BatchAddSheet(model: model, text: "https://e.example/f[1-3].zip"), size: CGSize(width: 640, height: 640))
            _ = await check("Add Torrent", AddTorrentSheet(model: model, prefill: AddTorrentPrefill(magnet: Fixtures.magnet)),
                            size: CGSize(width: 720, height: 700))
            _ = await check("File selection", TorrentFileSelectionSheet(model: model, torrentID: Self.torrent.id, metadata: Fixtures.metadata),
                            size: CGSize(width: 640, height: 520))
            _ = await check("Schedule editor", ScheduleEditorSheet(model: model, schedule: nil), size: CGSize(width: 520, height: 620))
        }

        @Test("Empty and loading states render")
        func emptyStates() async {
            let env = TestEnvironment.make()
            let model = await env.startedModel()
            defer { model.stop() }
            model.coordinator.selection = .downloads(.all)
            _ = await check("Empty downloads", MainView(model: model))
            model.coordinator.selection = .torrents(.all)
            _ = await check("Empty torrents", MainView(model: model))
            model.coordinator.selection = .scheduler
            _ = await check("Empty scheduler", MainView(model: model))
            _ = await check("Empty state", EmptyStateView("Nothing", systemImage: "tray", message: "Empty", actionTitle: "Add", action: {})
                .background(Palette.windowBackground), size: CGSize(width: 500, height: 400))
            _ = await check("Loading", LoadingStateView().background(Palette.windowBackground), size: CGSize(width: 500, height: 400))
        }
    }
}
