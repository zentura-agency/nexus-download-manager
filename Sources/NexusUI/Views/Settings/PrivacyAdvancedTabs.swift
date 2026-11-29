import SwiftUI
import NexusCore

struct PrivacySettingsTab: View {
    let vm: SettingsViewModel
    @ViewState private var confirmClear = false

    var body: some View {
        Form {
            Section("BitTorrent") {
                Toggle("Show full peer IP addresses", isOn: vm.binding(\.privacy.showPeerIPAddresses))
                Text("When off, the last part of each peer address is hidden in the Peers tab.")
                    .font(Typography.caption).foregroundStyle(Palette.secondaryLabel)
            }
            Section("Download Safety") {
                Toggle("Ask before downloading programs from sites I haven't used before", isOn: vm.binding(\.privacy.warnRiskyDownloads))
                Text("Also when a program comes over plain http, from a bare IP address, or with a name that hides its type. Archives from new sites get a note.")
                    .font(Typography.caption).foregroundStyle(Palette.secondaryLabel)
                Toggle("Check downloaded programs and installers", isOn: vm.binding(\.privacy.checkDownloadedPrograms))
                Text("Disk images, installers and apps are checked with Gatekeeper (signature and Apple notarization). Any download is also scanned with ClamAV when it is installed (Homebrew: brew install clamav). macOS checks every download again when you open it.")
                    .font(Typography.caption).foregroundStyle(Palette.secondaryLabel)
                    .fixedSize(horizontal: false, vertical: true)
                if !vm.settings.privacy.trustedSites.isEmpty {
                    ForEach(vm.settings.privacy.trustedSites, id: \.self) { site in
                        LabeledContent(site) {
                            Button("Remove") {
                                Task { _ = await vm.model.updateSettings { $0.privacy.trustedSites.removeAll { $0 == site } } }
                            }
                            .controlSize(.small)
                        }
                    }
                }
            }
            Section("Updates") {
                Toggle("Check for updates automatically", isOn: vm.automaticUpdatesBinding)
                    .disabled(!vm.updaterAvailable)
                if vm.updaterAvailable {
                    Button("Check Now") { Task { await vm.checkForUpdatesNow() } }
                } else {
                    DisabledReason(text: "This build has no update feed configured, so Nexus never contacts an update server.")
                }
            }
            Section("History") {
                Picker("Keep history", selection: vm.binding(\.privacy.historyRetentionDays)) {
                    Text("Forever").tag(0)
                    Text("1 week").tag(7)
                    Text("1 month").tag(30)
                    Text("3 months").tag(90)
                    Text("1 year").tag(365)
                }
                Button("Clear History…", role: .destructive) { confirmClear = true }
            }
            Section("Network Connections Nexus Makes") {
                ForEach(SettingsViewModel.networkConnections, id: \.title) { entry in
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        Text(entry.title).font(Typography.body.weight(.medium))
                        Text(entry.detail).font(Typography.caption).foregroundStyle(Palette.secondaryLabel)
                    }
                    .accessibilityElement(children: .combine)
                }
                Text("Nexus has no analytics or telemetry.")
                    .font(Typography.caption).foregroundStyle(Palette.secondaryLabel)
            }
        }
        .formStyle(.grouped)
        .confirmationDialog("Clear all history?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Clear History", role: .destructive) { Task { await vm.model.clearHistory() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Activity history and statistics will be deleted. Downloads and torrents are kept.")
        }
    }
}

struct AdvancedSettingsTab: View {
    let vm: SettingsViewModel

    var body: some View {
        Form {
            Section("Resources") {
                NumberStepperField(title: "Total HTTP connections", value: vm.binding(\.resources.maxTotalHTTPConnections), range: 1...256)
                NumberStepperField(title: "Write buffer per connection (KB)", value: Binding(
                    get: { vm.settings.resources.writeBufferSize / 1024 },
                    set: { v in Task { await vm.model.updateSettings { $0.resources.writeBufferSize = v * 1024 } } }),
                    range: 64...16_384, step: 64)
                LabeledContent("Save progress every") {
                    HStack(spacing: Spacing.xs) {
                        TextField("Interval", value: vm.binding(\.resources.progressPersistInterval), format: .number)
                            .labelsHidden().multilineTextAlignment(.trailing).frame(width: 60)
                        Text("seconds").foregroundStyle(Palette.secondaryLabel)
                    }
                }
            }
            DatabaseSection(vm: vm)
            Section("About") {
                LabeledContent("Version", value: vm.model.appVersion)
                LabeledContent("Data folder") {
                    HStack {
                        Text(vm.model.services.paths.root.path)
                            .lineLimit(1).truncationMode(.middle)
                            .foregroundStyle(Palette.secondaryLabel)
                            .textSelection(.enabled)
                        Button("Open") { vm.openDataFolder() }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

/// Database backup/restore and maintenance.
struct DatabaseSection: View {
    let vm: SettingsViewModel

    var body: some View {
        let busy = vm.busyOperation != nil
        Section("Database") {
            LabeledContent("Size", value: vm.databaseSize.map { Formatting.bytes($0) } ?? "—")
            LabeledContent("Migrations", value: vm.migrations.isEmpty ? "—" : "\(vm.migrations.count) applied (latest: \(vm.migrations.last ?? ""))")
            HStack {
                Button("Back Up…") { Task { await vm.backup() } }
                Button("Restore…") { Task { await vm.chooseRestoreFile() } }
                Button("Integrity Check") { Task { await vm.integrityCheck() } }
                Button("Vacuum") { Task { await vm.vacuum() } }
                if let op = vm.busyOperation {
                    ProgressView().controlSize(.small)
                    Text(op).font(Typography.caption).foregroundStyle(Palette.secondaryLabel)
                }
            }
            .disabled(busy)
            if let result = vm.integrityResult {
                Label(result == "ok" ? "Integrity check passed" : result,
                      systemImage: result == "ok" ? "checkmark.seal" : "exclamationmark.triangle")
                    .font(Typography.caption)
                    .foregroundStyle(result == "ok" ? StatusTone.success.color : StatusTone.error.color)
                    .textSelection(.enabled)
            }
        }
        .task { await vm.loadDatabaseInfo() }
        .confirmationDialog("Restore the database?",
                            isPresented: Binding(get: { vm.pendingRestoreURL != nil }, set: { if !$0 { vm.pendingRestoreURL = nil } }),
                            titleVisibility: .visible) {
            Button("Restore", role: .destructive) { Task { await vm.confirmRestore() } }
            Button("Cancel", role: .cancel) { vm.pendingRestoreURL = nil }
        } message: {
            Text("All current downloads, torrents, categories, schedules and settings are replaced with the contents of “\(vm.pendingRestoreURL?.lastPathComponent ?? "")”. Consider backing up first.")
        }
    }
}
