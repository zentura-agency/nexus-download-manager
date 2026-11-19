import SwiftUI
import NexusCore

struct GeneralSettingsTab: View {
    let vm: SettingsViewModel

    var body: some View {
        let s = vm.settings
        Form {
            Section("Appearance") {
                Picker("Theme", selection: vm.themeBinding) {
                    ForEach(AppTheme.allCases, id: \.self) { Text($0.displayName).tag($0) }
                }
                .pickerStyle(.segmented)
            }
            Section("Downloads Folder") {
                LabeledContent("Default folder") {
                    HStack {
                        Text(s.general.defaultDownloadDirectory.isEmpty ? AppPaths.defaultDownloadsDirectory.path : s.general.defaultDownloadDirectory)
                            .lineLimit(1).truncationMode(.middle)
                            .foregroundStyle(Palette.secondaryLabel)
                        Button("Choose…") { Task { await vm.chooseDefaultDownloadFolder() } }
                    }
                }
                Toggle("Organize downloads into category folders", isOn: vm.binding(\.general.organizeByCategory))
                Picker("If a file already exists", selection: vm.binding(\.general.fileConflictPolicy)) {
                    Text("Keep both (rename)").tag(FileConflictPolicy.rename)
                    Text("Replace").tag(FileConflictPolicy.overwrite)
                    Text("Fail the download").tag(FileConflictPolicy.fail)
                }
                Toggle("Ask before deleting files", isOn: vm.binding(\.general.confirmBeforeDeletingFiles))
            }
            Section("Behavior") {
                Toggle("Show notifications when transfers finish or fail", isOn: vm.binding(\.general.showNotifications))
                Toggle("Keep running in the menu bar", isOn: vm.binding(\.general.keepRunningInMenuBar))
                Toggle("Launch at login", isOn: vm.launchAtLoginBinding)
                    .disabled(!LoginItem.isSupported)
                if !LoginItem.isSupported {
                    DisabledReason(text: LoginItem.unsupportedReason)
                } else if LoginItem.requiresApproval {
                    DisabledReason(text: "Approve Nexus in System Settings › General › Login Items.")
                }
                Toggle("Resume unfinished downloads at launch", isOn: vm.binding(\.general.autoResumeOnLaunch))
                Toggle("Keep the Mac awake while downloading", isOn: vm.binding(\.downloads.keepAwakeWhileDownloading))
                    .help("Stops the Mac from going to sleep on its own while downloads run. The screen can still turn off.")
                Toggle("Offer to download links copied to the clipboard", isOn: vm.binding(\.general.monitorClipboard))
            }
        }
        .formStyle(.grouped)
    }
}

struct DownloadSettingsTab: View {
    let vm: SettingsViewModel

    var body: some View {
        Form {
            Section("Connections") {
                NumberStepperField(title: "Connections per download", value: vm.binding(\.downloads.connectionsPerDownload), range: 1...32)
                NumberStepperField(title: "Simultaneous downloads", value: vm.binding(\.downloads.maxConcurrentDownloads), range: 1...32)
                let limit = EffectiveConcurrency(globalLimit: vm.settings.downloads.maxConcurrentDownloads, queues: vm.model.queues)
                Label(limit.explanation, systemImage: limit.limitingQueue == nil ? "info.circle" : "exclamationmark.circle")
                    .font(Typography.caption)
                    .foregroundStyle(limit.limitingQueue == nil ? Palette.secondaryLabel : StatusTone.warning.color)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel(limit.explanation)
                Toggle("Adapt connection count to throughput", isOn: vm.binding(\.downloads.adaptiveConnections))
                RateLimitField(title: "Global speed limit", bytesPerSecond: vm.binding(\.downloads.globalSpeedLimit))
            }
            Section("Reliability") {
                NumberStepperField(title: "Retries", value: vm.binding(\.downloads.maxRetries), range: 0...50)
                LabeledContent("Connection timeout") {
                    HStack(spacing: Spacing.xs) {
                        TextField("Timeout", value: vm.binding(\.downloads.connectionTimeoutSeconds), format: .number)
                            .labelsHidden().multilineTextAlignment(.trailing).frame(width: 70)
                        Text("seconds").foregroundStyle(Palette.secondaryLabel)
                    }
                }
                Toggle("Compute SHA-256 when a download completes", isOn: vm.binding(\.downloads.computeSHA256OnCompletion))
                Toggle("Warn about duplicate URLs", isOn: vm.binding(\.downloads.detectDuplicates))
            }
            Section("HTTP") {
                CommitTextField("User agent", value: vm.binding(\.downloads.userAgent), prompt: "NexusDownloadManager/1.0")
                Toggle("Allow redirects from HTTPS to HTTP", isOn: vm.binding(\.downloads.allowInsecureRedirects))
                if vm.settings.downloads.allowInsecureRedirects {
                    Label("Insecure redirects can expose downloads to tampering.", systemImage: "exclamationmark.triangle")
                        .font(Typography.caption)
                        .foregroundStyle(StatusTone.warning.color)
                }
            }
        }
        .formStyle(.grouped)
    }
}

struct NetworkSettingsTab: View {
    @Bindable var vm: SettingsViewModel

    var body: some View {
        let proxy = vm.settings.downloads.proxy
        let manual = proxy.kind != .none && proxy.kind != .system
        Form {
            Section("Proxy") {
                Picker("Proxy", selection: vm.binding(\.downloads.proxy.kind)) {
                    Text("None").tag(ProxyKind.none)
                    Text("Use system settings").tag(ProxyKind.system)
                    Text("HTTP").tag(ProxyKind.http)
                    Text("HTTPS").tag(ProxyKind.https)
                    Text("SOCKS5").tag(ProxyKind.socks5)
                }
                CommitTextField("Host", value: vm.binding(\.downloads.proxy.host), prompt: "proxy.example.com")
                    .disabled(!manual)
                LabeledContent("Port") {
                    TextField("Port", value: vm.binding(\.downloads.proxy.port), format: .number.grouping(.never))
                        .labelsHidden().multilineTextAlignment(.trailing).frame(width: 80)
                }
                .disabled(!manual)
                CommitTextField("Username", value: vm.binding(\.downloads.proxy.username), prompt: "Optional")
                    .disabled(!manual)
                HStack {
                    SecureField("Password", text: $vm.proxyPassword, prompt: Text(proxy.hasPassword ? "Saved in Keychain" : "Optional"))
                    Button("Save") { Task { await vm.saveProxyPassword() } }
                        .disabled(!manual || !vm.canSavePassword || vm.proxyPassword.isEmpty || vm.isSavingPassword)
                    Button("Remove") { Task { await vm.removeProxyPassword() } }
                        .disabled(!manual || !vm.canSavePassword || !proxy.hasPassword || vm.isSavingPassword)
                }
                .disabled(!manual)
                if !vm.canSavePassword {
                    DisabledReason(text: "Password storage isn't available in this build.")
                } else {
                    DisabledReason(text: "The password is stored in your Keychain, never in the database.")
                }
                Toggle("Also use the proxy for BitTorrent", isOn: vm.binding(\.downloads.proxy.applyToTorrents))
                    .disabled(proxy.kind == .none)
            }
        }
        .formStyle(.grouped)
    }
}
