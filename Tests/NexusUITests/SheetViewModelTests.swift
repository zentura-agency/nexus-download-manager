import Testing
import Foundation
@testable import NexusCore
@testable import NexusUI

extension StatefulUITests {
    @Suite("Sheet and screen view models")
    @MainActor
    struct SheetViewModelTests {
        @Test("Add Download builds a request with credentials moved out of the URL")
        func addDownload() async {
            let env = TestEnvironment.make()
            let model = await env.startedModel()
            defer { model.stop() }
            let vm = AddDownloadViewModel(model: model, prefill: AddDownloadPrefill(url: "https://user:pw@example.com/a/file.zip"))
            #expect(vm.fileName == "file.zip")
            #expect(vm.username == "user")
            #expect(vm.connections == 8)
            vm.expectedSHA256 = String(repeating: "A", count: 64)
            vm.speedLimitText = "500 KB"
            #expect(vm.problems.isEmpty)
            #expect(await vm.submit())
            let request = await env.downloads.addedRequests.last
            #expect(request?.url.absoluteString == "https://example.com/a/file.zip")
            #expect(request?.username == "user")
            #expect(request?.password == "pw")
            #expect(request?.maxConnections == 8)
            #expect(request?.speedLimit == Int64(500 * 1024))
            #expect(request?.expectedSHA256 == String(repeating: "a", count: 64))
            #expect(request?.destinationDirectory == nil, "the engine applies organize-by-category")
            #expect(model.downloads.rows.count == 1)
        }

        @Test("Duplicate URLs offer “Add anyway”")
        func duplicate() async {
            let env = TestEnvironment.make()
            let model = await env.startedModel()
            defer { model.stop() }
            await env.downloads.setDuplicateError(.duplicate("file.zip"))
            let vm = AddDownloadViewModel(model: model, prefill: AddDownloadPrefill(url: "https://example.com/file.zip"))
            #expect(await vm.submit() == false)
            #expect(vm.duplicateMessage != nil)
            #expect(await vm.submit(allowDuplicate: true))
            #expect(await env.downloads.addedRequests.last?.allowDuplicate == true)
        }

        @Test("Probe fills the file name and resumability")
        func probe() async {
            let env = TestEnvironment.make()
            let model = await env.startedModel()
            defer { model.stop() }
            let url = URL(string: "https://example.com/download?id=7")!
            await env.downloads.setProbe(RemoteResourceInfo(finalURL: url, statusCode: 200, contentLength: 5_000,
                                                            acceptsRanges: false, etag: nil, lastModified: nil,
                                                            mimeType: "application/pdf", suggestedFileName: "../Report"))
            let vm = AddDownloadViewModel(model: model, prefill: AddDownloadPrefill(url: url.absoluteString))
            await vm.probe()
            #expect(vm.fileName == "Report.pdf")
            guard case .done(let info) = vm.probeState else {
                Issue.record("probe did not finish")
                return
            }
            #expect(info.contentLength == 5_000)
            #expect(!info.acceptsRanges)

            await env.downloads.setProbe(nil, error: .httpStatus(404))
            await vm.probe()
            if case .failed(let message) = vm.probeState {
                #expect(message.contains("404"))
            } else {
                Issue.record("expected a failed probe")
            }
        }

        @Test("Batch add previews ranges and invalid lines and adds all URLs")
        func batch() async {
            let env = TestEnvironment.make()
            let model = await env.startedModel()
            defer { model.stop() }
            let vm = BatchAddViewModel(model: model, text: "https://e.example/f[1-3].zip\njavascript:alert(1)\n# comment")
            #expect(vm.preview.urls.count == 3)
            #expect(vm.preview.invalid.count == 1)
            #expect(await vm.submit())
            #expect(await env.downloads.calls.contains("addBatch"))
            #expect(await env.downloads.addedRequests.map(\.url.lastPathComponent) == ["f1.zip", "f2.zip", "f3.zip"])
            #expect(model.downloads.rows.count == 3)
        }

        @Test("Batch: rejected links are reported, never counted as added (B16)")
        func batchPartial() async throws {
            let env = TestEnvironment.make()
            await env.downloads.setBatchRejected(["/f2.zip"])
            let model = await env.startedModel()
            defer { model.stop() }
            let vm = BatchAddViewModel(model: model, text: "https://e.example/f[1-3].zip")
            #expect(await vm.submit())
            #expect(model.downloads.rows.count == 2)
            let banner = try #require(model.coordinator.banners.last)
            #expect(banner.title == "Some links weren't added")
            #expect(banner.message.contains("2 of 3"))
            #expect(banner.style == .error)
            #expect(BatchAddViewModel.summary(requested: 3, added: 3).0 == "Batch added")
        }

        @Test("Media sheet: DRM shows the protected message; variants become media downloads")
        func media() async throws {
            let variant = MediaVariant(id: "720", kind: .hls, url: URL(string: "https://v.example/720.m3u8")!,
                                       width: 1280, height: 720, bandwidth: 2_500_000, codecs: "avc1",
                                       estimatedSizeBytes: 50_000_000, outputExtension: "mp4", label: "720p")
            let candidate = MediaCandidate(url: URL(string: "https://v.example/master.m3u8")!, kind: .hls,
                                           pageURL: URL(string: "https://v.example/watch"), pageTitle: "My: Clip")

            let protectedEnv = TestEnvironment.make(media: FakeMediaInspector(error: .protectedContent("FairPlay")))
            let protectedModel = await protectedEnv.startedModel()
            let protectedVM = MediaSheetViewModel(model: protectedModel, candidate: candidate)
            await protectedVM.load()
            #expect(protectedVM.state == .protected)
            #expect(MediaSheetViewModel.protectedMessage == "This media is DRM-protected and can't be downloaded.")
            protectedModel.stop()

            let env = TestEnvironment.make(media: FakeMediaInspector(variants: [variant]))
            let model = await env.startedModel()
            defer { model.stop() }
            let vm = MediaSheetViewModel(model: model, candidate: candidate)
            await vm.load()
            #expect(vm.variants == [variant])
            #expect(await vm.download())
            let request = try #require(await env.downloads.addedRequests.last)
            #expect(request.kind == .hls)
            #expect(request.source == .media)
            #expect(request.fileName == "My - Clip [720p].mp4")
            let json = try #require(request.mediaVariantJSON?.data(using: .utf8))
            #expect(try JSONDecoder().decode(MediaVariant.self, from: json) == variant)
            #expect(request.headers.contains(HTTPHeader(name: "Referer", value: "https://v.example/watch")))
        }

        @Test("Magnet with “select files after metadata” opens file selection when metadata arrives")
        func magnetFlow() async throws {
            let env = TestEnvironment.make()
            let model = await env.startedModel()
            defer { model.stop() }
            let vm = AddTorrentViewModel(model: model, prefill: AddTorrentPrefill(magnet: Fixtures.magnet))
            await vm.loadPrefill()
            #expect(vm.drafts.count == 1)
            #expect(vm.drafts.first?.displayName == "Big Buck Bunny")
            #expect(vm.selectFilesAfterMetadata)
            #expect(await vm.submit())
            let request = await env.torrents.addedRequests.last
            #expect(request?.selectFilesAfterMetadata == true)
            let id = try #require(model.torrents.rows.first?.id)
            #expect(model.awaitingMetadataSelection.contains(id))
            env.torrents.emit(.metadataReceived(id, Fixtures.metadata))
            #expect(await eventually { model.coordinator.sheet == .torrentFileSelection(torrentID: id, metadata: Fixtures.metadata) })
            #expect(await model.setFilePriorities(id, priorities: [1: .skip]))
            #expect(await env.torrents.filePriorityChanges.last?.1 == [1: .skip])
        }

        @Test(".torrent files are inspected and file selection is sent with the request")
        func torrentFile() async throws {
            let env = TestEnvironment.make(inspectResult: Fixtures.metadata)
            let model = await env.startedModel()
            defer { model.stop() }
            let file = env.root.appendingPathComponent("ubuntu.torrent")
            try FileManager.default.createDirectory(at: env.root, withIntermediateDirectories: true)
            try Data("d4:infod4:name6:ubuntuee".utf8).write(to: file)
            defer { try? FileManager.default.removeItem(at: env.root) }
            let vm = AddTorrentViewModel(model: model, prefill: AddTorrentPrefill(files: [file]))
            await vm.loadPrefill()
            let draft = try #require(vm.drafts.first)
            #expect(draft.metadata?.name == "Ubuntu ISO")
            #expect(draft.tree.first?.name == "Ubuntu")
            let readme = try #require(draft.tree.first?.children?.first { $0.name == "README.txt" })
            vm.toggle(readme, in: draft.id)
            vm.startPaused = true
            #expect(await vm.submit())
            let request = try #require(await env.torrents.addedRequests.last)
            #expect(request.filePriorities[1] == .skip)
            #expect(request.filePriorities[0] == .normal)
            #expect(request.startPaused)
            #expect(!request.selectFilesAfterMetadata)
        }

        @Test("Torrent detail refreshes about once per tick and stops when cancelled")
        func detailRefresh() async {
            let t = Fixtures.torrent("Arch")
            let env = TestEnvironment.make(torrents: [t])
            await env.torrents.setDetails(files: Fixtures.metadata.files, peers: Fixtures.peers, trackers: Fixtures.trackers)
            let model = await env.startedModel()
            defer { model.stop() }
            let vm = TorrentDetailViewModel(model: model, torrentID: t.id)
            let task = Task { await vm.run(tab: .peers, interval: .milliseconds(20)) }
            #expect(await eventually { vm.refreshCount >= 3 })
            task.cancel()
            await task.value
            let count = vm.refreshCount
            try? await Task.sleep(for: .milliseconds(100))
            #expect(vm.refreshCount == count, "no refreshes after cancellation")
            #expect(vm.peers == Fixtures.peers)
            await vm.refresh(.trackers)
            await vm.refresh(.pieces)
            await vm.refresh(.files)
            #expect(vm.trackers.count == 2)
            #expect(vm.pieces?.pieceCount == 16)
            #expect(vm.fileTree.first?.fileIndices.sorted() == [0, 1, 2])
        }

        @Test("Statistics and browser integration view models load from services")
        func screens() async {
            let env = TestEnvironment.make()
            let model = await env.startedModel()
            defer { model.stop() }
            let stats = StatisticsViewModel(model: model)
            await stats.load()
            #expect(stats.completedCount == 3)
            #expect(stats.daily.count == 30)
            stats.sampleResources()
            #expect((stats.resources?.threadCount ?? 0) > 0)
            #expect((stats.resources?.residentBytes ?? 0) > 0)

            let browser = BrowserIntegrationViewModel(model: model)
            await browser.refresh()
            #expect(browser.isListening == true)
            #expect(browser.state(for: .chrome).isHostInstalled)
            await browser.installHost(.firefox)
            await browser.setEnabled(.firefox, enabled: true)
            #expect(await env.browser.calls == ["install:firefox", "enabled:firefox:true"])
            #expect(browser.state(for: .firefox).isHostInstalled)
            #expect(!BrowserIntegrationViewModel.usesNativeHost(.safari))
            #expect(BrowserIntegrationViewModel.instructions(for: .chrome).contains { $0.contains("Load unpacked") })
            #expect(BrowserIntegrationViewModel.instructions(for: .firefox).contains { $0.contains("about:debugging") })
            #expect(BrowserIntegrationViewModel.instructions(for: .safari).contains { $0.contains("Allow Unsigned Extensions") })
        }

        @Test("Opening URLs routes to the right sheet")
        func handleOpen() async {
            let env = TestEnvironment.make()
            let model = await env.startedModel()
            defer { model.stop() }
            model.handleOpen(urls: [URL(string: Fixtures.magnet)!])
            #expect(model.coordinator.sheet == .addTorrent(AddTorrentPrefill(magnet: Fixtures.magnet, files: [])))
            model.coordinator.dismissSheet()
            model.handleOpen(urls: [URL(string: "https://example.com/a.zip")!])
            #expect(model.coordinator.sheet == .addDownload(AddDownloadPrefill(url: "https://example.com/a.zip")))
            model.coordinator.dismissSheet()
            model.handleOpen(urls: [URL(fileURLWithPath: "/tmp/x.torrent")])
            #expect(model.coordinator.sheet == .addTorrent(AddTorrentPrefill(files: [URL(fileURLWithPath: "/tmp/x.torrent")])))
            model.coordinator.dismissSheet()
            model.handleOpen(urls: [URL(string: "https://e.com/1")!, URL(string: "https://e.com/2")!])
            #expect(model.coordinator.sheet == .batchAdd("https://e.com/1\nhttps://e.com/2"))
            model.coordinator.dismissSheet()
            model.handleOpen(urls: [URL(fileURLWithPath: "/tmp/readme.txt")])
            #expect(model.coordinator.sheet == nil)
            #expect(model.coordinator.banners.contains { $0.style == .error })
            model.presentAddDownload(url: URL(string: "https://example.com/b.zip")!, referrer: URL(string: "https://example.com"), fileName: "b.zip")
            if case .addDownload(let prefill) = model.coordinator.sheet {
                #expect(prefill.fileName == "b.zip")
                #expect(prefill.referrer?.absoluteString == "https://example.com")
            } else {
                Issue.record("expected the add download sheet")
            }
        }
    }
}
