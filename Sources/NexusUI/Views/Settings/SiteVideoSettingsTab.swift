import SwiftUI
import Observation
import NexusCore

/// Status and actions for the site tools (yt-dlp, Deno, ffmpeg).
@MainActor @Observable
final class SiteToolsViewModel {
    let model: AppModel
    var status: SiteToolsStatus?
    var busy: String?
    var message: String?

    init(model: AppModel) { self.model = model }

    var tools: (any SiteToolStatusProviding)? { model.services.siteTools }

    func refresh() async {
        status = await tools?.toolsStatus()
    }

    func run(_ label: String, _ work: @escaping @MainActor (any SiteToolStatusProviding) async throws -> String?) async {
        guard let tools, busy == nil else { return }
        busy = label
        message = nil
        do {
            message = try await work(tools)
        } catch {
            message = (error as? NexusError)?.errorDescription ?? error.localizedDescription
        }
        busy = nil
        await refresh()
    }

    func installAll() async {
        await run("Installing…") { tools in
            try await tools.install([.ytDlp, .deno, .ffmpeg])
            await self.model.updateSettings {
                $0.siteVideo.enabled = true
                $0.siteVideo.noticeAcknowledged = true
            }
            return "Installed and verified."
        }
    }

    func checkForUpdates() async {
        await run("Checking…") { tools in
            let changed = try await tools.checkForUpdates()
            await self.model.updateSettings { $0.siteVideo.lastUpdateCheck = Date() }
            return changed ? "Updated to the newest versions." : "Everything is up to date."
        }
    }

    func rollback(_ tool: SiteTool) async {
        await run("Rolling back…") { tools in
            try await tools.rollback(tool)
            return "\(tool.displayName) is back to the previous version."
        }
    }

    func remove(_ tool: SiteTool) async {
        await run("Removing…") { tools in
            try await tools.remove(tool)
            return "\(tool.displayName) was removed."
        }
    }
}

/// Settings → Site Video: the tools, updates, quality defaults and browser-session use.
struct SiteVideoSettingsTab: View {
    let vm: SettingsViewModel
    @ViewState private var tools: SiteToolsViewModel

    init(vm: SettingsViewModel) {
        self.vm = vm
        _tools = ViewState(initialValue: SiteToolsViewModel(model: vm.model))
    }

    var body: some View {
        Form {
            Section("Components") {
                if let status = tools.status {
                    ForEach(status.tools, id: \.tool) { item in
                        LabeledContent(item.tool.displayName) {
                            HStack(spacing: Spacing.s) {
                                Text(item.isInstalled ? (item.version ?? "Installed") : "Not installed")
                                    .foregroundStyle(item.problem == nil ? Palette.secondaryLabel : StatusTone.error.color)
                                    .help(item.problem ?? item.source ?? "")
                                Menu {
                                    Button("Roll Back to Previous Version") { Task { await tools.rollback(item.tool) } }
                                    Button("Remove", role: .destructive) { Task { await tools.remove(item.tool) } }
                                } label: { Image(systemName: "ellipsis.circle") }
                                    .menuStyle(.borderlessButton).fixedSize()
                                    .disabled(!item.isInstalled || tools.busy != nil)
                            }
                        }
                    }
                } else {
                    ProgressView().controlSize(.small)
                }
                HStack {
                    if tools.status?.isComplete == true {
                        Button("Check for Updates") { Task { await tools.checkForUpdates() } }
                    } else if tools.status?.isReady == true {
                        // An install that stopped part-way: installs what's missing (yt-dlp is kept).
                        Button("Install Missing Components") { Task { await tools.installAll() } }
                    } else {
                        Button("Install") { Task { await tools.installAll() } }
                    }
                    if let busy = tools.busy {
                        ProgressView().controlSize(.small)
                        Text(busy).foregroundStyle(Palette.secondaryLabel)
                    } else if let message = tools.message {
                        Text(message).font(Typography.caption).foregroundStyle(Palette.secondaryLabel)
                    }
                }
                .disabled(tools.busy != nil || tools.tools == nil)
                Text(MediaSheetViewModel.siteNotice)
                    .font(Typography.caption).foregroundStyle(Palette.secondaryLabel)
                Toggle("Update automatically", isOn: vm.binding(\.siteVideo.autoUpdate))
                Picker("Release channel", selection: vm.binding(\.siteVideo.channel)) {
                    Text("Stable").tag(SiteEngineChannel.stable)
                    Text("Nightly (fixes site changes sooner)").tag(SiteEngineChannel.nightly)
                }
                Toggle("Try the nightly version when a site has changed", isOn: vm.binding(\.siteVideo.autoEscalateToNightly))
            }
            Section("Defaults") {
                Picker("Download", selection: vm.binding(\.siteVideo.defaultMode)) {
                    Text("Video").tag(SiteDownloadMode.video)
                    Text("Audio only").tag(SiteDownloadMode.audio)
                }
                Picker("Video quality", selection: vm.binding(\.siteVideo.defaultVideoQuality)) {
                    Text("Best").tag(SiteVideoQuality.best)
                    ForEach([SiteVideoQuality.p2160, .p1440, .p1080, .p720, .p480], id: \.self) { q in
                        Text("Up to \(q.rawValue)p").tag(q)
                    }
                }
                Picker("Audio format", selection: vm.binding(\.siteVideo.defaultAudioFormat)) {
                    Text("M4A (original AAC)").tag(SiteAudioFormat.m4a)
                    Text("MP3").tag(SiteAudioFormat.mp3)
                }
                Toggle("Prefer MP4 files that play everywhere (H.264)", isOn: vm.binding(\.siteVideo.preferCompatibleMP4))
            }
            Section("Browser session") {
                Picker("Use my browser session", selection: vm.binding(\.siteVideo.cookiesMode)) {
                    Text("Never").tag(SiteCookiesMode.off)
                    Text("Ask when a site needs sign-in").tag(SiteCookiesMode.askOnLoginErrors)
                }
                Text("Some videos need you to be signed in. With “Ask”, Nexus offers to retry with your browser session for that site; it is sent only by the Nexus extension, stays on this Mac and is never shared.")
                    .font(Typography.caption).foregroundStyle(Palette.secondaryLabel)
            }
        }
        .formStyle(.grouped)
        .task { await tools.refresh() }
    }
}
