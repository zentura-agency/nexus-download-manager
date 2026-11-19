import SwiftUI
import NexusCore

struct TorrentSettingsTab: View {
    let vm: SettingsViewModel

    var body: some View {
        let t = vm.settings.torrents
        Form {
            Section("Connection") {
                LabeledContent("Listening port") {
                    TextField("Port", value: vm.binding(\.torrents.listenPort), format: .number.grouping(.never))
                        .labelsHidden().multilineTextAlignment(.trailing).frame(width: 80)
                }
                .help("0 picks a random port")
                Toggle("DHT (decentralized peer discovery)", isOn: vm.binding(\.torrents.enableDHT))
                Toggle("Peer exchange (PEX)", isOn: vm.binding(\.torrents.enablePEX))
                Toggle("Local peer discovery", isOn: vm.binding(\.torrents.enableLSD))
                Toggle("UPnP port mapping", isOn: vm.binding(\.torrents.enableUPnP))
                Toggle("NAT-PMP port mapping", isOn: vm.binding(\.torrents.enableNATPMP))
                Picker("Encryption", selection: vm.binding(\.torrents.encryption)) {
                    Text("Prefer encryption").tag(TorrentEncryptionMode.enabled)
                    Text("Require encryption").tag(TorrentEncryptionMode.forced)
                    Text("Disable encryption").tag(TorrentEncryptionMode.disabled)
                }
                Toggle("Anonymous mode", isOn: vm.binding(\.torrents.anonymousMode))
            }
            Section("Speed") {
                RateLimitField(title: "Download limit", bytesPerSecond: vm.binding(\.torrents.globalDownloadLimit))
                RateLimitField(title: "Upload limit", bytesPerSecond: vm.binding(\.torrents.globalUploadLimit))
            }
            Section("Limits") {
                NumberStepperField(title: "Global connections", value: vm.binding(\.torrents.maxConnections), range: 10...5000, step: 10)
                NumberStepperField(title: "Connections per torrent", value: vm.binding(\.torrents.maxConnectionsPerTorrent), range: 2...1000, step: 5)
                NumberStepperField(title: "Upload slots per torrent", value: vm.binding(\.torrents.maxUploadSlotsPerTorrent), range: 1...100)
                NumberStepperField(title: "Active downloads", value: vm.binding(\.torrents.maxActiveDownloads), range: 1...100)
                NumberStepperField(title: "Active seeds", value: vm.binding(\.torrents.maxActiveSeeds), range: 0...100)
                NumberStepperField(title: "Active torrents", value: vm.binding(\.torrents.maxActiveTorrents), range: 1...200)
            }
            Section("Seeding") {
                Toggle("Seed indefinitely", isOn: vm.binding(\.torrents.seedIndefinitely))
                Toggle("Stop at share ratio", isOn: Binding(
                    get: { t.seedRatioLimit != nil },
                    set: { on in Task { await vm.model.updateSettings { $0.torrents.seedRatioLimit = on ? ($0.torrents.seedRatioLimit ?? 1.0) : nil } } }))
                    .disabled(t.seedIndefinitely)
                if let ratio = t.seedRatioLimit {
                    LabeledContent("Ratio") {
                        TextField("Ratio", value: Binding(get: { ratio }, set: { v in
                            Task { await vm.model.updateSettings { $0.torrents.seedRatioLimit = max(0, v) } }
                        }), format: .number.precision(.fractionLength(0...2)))
                            .labelsHidden().multilineTextAlignment(.trailing).frame(width: 70)
                    }
                    .disabled(t.seedIndefinitely)
                }
                Toggle("Stop after seeding time", isOn: Binding(
                    get: { t.seedTimeLimitMinutes != nil },
                    set: { on in Task { await vm.model.updateSettings { $0.torrents.seedTimeLimitMinutes = on ? ($0.torrents.seedTimeLimitMinutes ?? 1440) : nil } } }))
                    .disabled(t.seedIndefinitely)
                if let minutes = t.seedTimeLimitMinutes {
                    NumberStepperField(title: "Minutes", value: Binding(get: { minutes }, set: { v in
                        Task { await vm.model.updateSettings { $0.torrents.seedTimeLimitMinutes = max(1, v) } }
                    }), range: 1...525_600, step: 30)
                    .disabled(t.seedIndefinitely)
                }
            }
            Section("Files") {
                LabeledContent("Default save folder") {
                    HStack {
                        Text(t.defaultSavePath.isEmpty ? "Same as downloads" : t.defaultSavePath)
                            .lineLimit(1).truncationMode(.middle)
                            .foregroundStyle(Palette.secondaryLabel)
                        Button("Choose…") { Task { await vm.chooseTorrentSavePath() } }
                        if !t.defaultSavePath.isEmpty {
                            Button("Reset") { Task { await vm.model.updateSettings { $0.torrents.defaultSavePath = "" } } }
                        }
                    }
                }
                Toggle("Choose files before downloading magnet links", isOn: vm.binding(\.torrents.askForFileSelection))
            }
        }
        .formStyle(.grouped)
    }
}

struct BrowserSettingsTab: View {
    let vm: SettingsViewModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Form {
            Section("Capture") {
                Toggle("Take over downloads from browsers", isOn: vm.binding(\.browser.captureEnabled))
                Toggle("Show the download dialog for browser downloads", isOn: vm.binding(\.browser.showDownloadPrompt))
                Text("Like IDM: a pop-up with the file name, size and folder lets you start now, download later or cancel. Off adds them immediately.")
                    .font(Typography.caption).foregroundStyle(Palette.secondaryLabel)
                CommitTextField("File types", value: vm.listBinding(\.browser.capturedExtensions), prompt: "Any file type")
                Text("Comma-separated extensions. Leave empty to capture every file type.")
                    .font(Typography.caption).foregroundStyle(Palette.secondaryLabel)
                CommitTextField("Never capture types", value: vm.listBinding(\.browser.excludedExtensions), prompt: "e.g. html, php")
                CommitTextField("Never capture from domains", value: vm.listBinding(\.browser.excludedDomains), prompt: "e.g. example.com")
                LabeledContent("Minimum size") {
                    HStack(spacing: Spacing.xs) {
                        TextField("Minimum size", value: Binding(
                            get: { vm.settings.browser.minimumCaptureSize / 1024 },
                            set: { v in Task { await vm.model.updateSettings { $0.browser.minimumCaptureSize = max(0, v) * 1024 } } }),
                                  format: .number)
                            .labelsHidden().multilineTextAlignment(.trailing).frame(width: 90)
                        Text("KB").foregroundStyle(Palette.secondaryLabel)
                    }
                }
            }
            Section("Extensions") {
                Toggle("Accept cookies from the extension", isOn: vm.binding(\.browser.acceptCookies))
                Text("Cookies let Nexus download files that require you to be signed in. They're stored only in the Keychain.")
                    .font(Typography.caption).foregroundStyle(Palette.secondaryLabel)
                Toggle("Detect videos and audio on web pages", isOn: vm.binding(\.browser.detectMedia))
                Text("Shows a download button over videos and audio players on web pages. DRM-protected media is never downloaded.")
                    .font(Typography.caption).foregroundStyle(Palette.secondaryLabel)
                Toggle("Connect to installed browsers automatically", isOn: vm.binding(\.browser.autoIntegrateBrowsers))
                Button("Open Browser Integration…") {
                    vm.model.coordinator.selection = .browserIntegration
                    openWindow(id: MainWindow.id)
                    NSApplication.shared.activate()
                }
            }
        }
        .formStyle(.grouped)
    }
}
