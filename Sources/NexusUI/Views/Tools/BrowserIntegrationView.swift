import SwiftUI
import NexusCore

/// Browser extension setup, native host management and detected media.
struct BrowserIntegrationView: View {
    let model: AppModel
    @ViewState private var vm: BrowserIntegrationViewModel

    init(model: AppModel) {
        self.model = model
        _vm = ViewState(initialValue: BrowserIntegrationViewModel(model: model))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.xl) {
                ipcStatus
                if !vm.isLoaded {
                    LoadingStateView(message: "Checking browsers…").frame(height: 160)
                } else {
                    ForEach(BrowserKind.allCases, id: \.self) { browser in
                        BrowserCard(vm: vm, browser: browser)
                    }
                }
                DetectedMediaSection(model: model, vm: vm)
            }
            .padding(Spacing.xl)
        }
        .navigationTitle("Browser Integration")
        .task { await vm.refresh() }
        .toolbar {
            Button {
                Task { await vm.refresh() }
            } label: {
                Label("Refresh", systemImage: "arrow.clockwise")
            }
            .help("Refresh browser status")
        }
    }

    private var ipcStatus: some View {
        let listening = vm.isListening
        let tone: StatusTone = listening == true ? .success : (listening == nil ? .neutral : .error)
        return HStack(spacing: Spacing.s) {
            Image(systemName: listening == true ? "dot.radiowaves.left.and.right" : "bolt.horizontal.circle")
                .foregroundStyle(tone.color)
                .accessibilityHidden(true)
            Text(listening == true ? "Listening for browser extensions" :
                 listening == nil ? "Checking the extension connection…" :
                 "Not listening — browser extensions can't reach Nexus. Restart Nexus to retry.")
            Spacer()
            Toggle("Capture downloads from browsers", isOn: Binding(
                get: { model.settings.browser.captureEnabled },
                set: { v in Task { await model.updateSettings { $0.browser.captureEnabled = v } } }))
        }
        .padding(Spacing.m)
        .background(Palette.controlBackground, in: RoundedRectangle(cornerRadius: Radius.m))
        .overlay(RoundedRectangle(cornerRadius: Radius.m).strokeBorder(Palette.separator))
        .accessibilityElement(children: .contain)
    }
}

/// One browser's status, controls and instructions.
struct BrowserCard: View {
    let vm: BrowserIntegrationViewModel
    let browser: BrowserKind

    var body: some View {
        let state = vm.state(for: browser)
        let busy = vm.busy.contains(browser)
        let usesHost = BrowserIntegrationViewModel.usesNativeHost(browser)
        VStack(alignment: .leading, spacing: Spacing.m) {
            HStack {
                Text(browser.displayName).font(Typography.sectionTitle)
                if busy { ProgressView().controlSize(.small) }
                Spacer()
                Toggle("Enabled", isOn: Binding(get: { state.isEnabled },
                                                set: { v in Task { await vm.setEnabled(browser, enabled: v) } }))
                    .toggleStyle(.switch)
                    .disabled(busy)
                    .accessibilityLabel("Enable \(browser.displayName) integration")
            }
            HStack(spacing: Spacing.xl) {
                if usesHost {
                    StatusBadge(title: state.isHostInstalled ? "Native host installed" : "Native host not installed",
                                symbolName: state.isHostInstalled ? "checkmark.circle" : "xmark.circle",
                                tone: state.isHostInstalled ? .success : .warning)
                } else {
                    StatusBadge(title: "Uses the Safari app extension", symbolName: "safari", tone: .info)
                }
                Text(state.lastSeenAt.map { "Last seen \($0.formatted(.relative(presentation: .named)))" } ?? "Extension not seen yet")
                    .font(Typography.caption)
                    .foregroundStyle(Palette.secondaryLabel)
                if let version = state.extensionVersion {
                    Text("Extension \(version)").font(Typography.caption).foregroundStyle(Palette.secondaryLabel)
                }
            }
            HStack(spacing: Spacing.s) {
                if usesHost {
                    if state.isHostInstalled {
                        Button("Uninstall Host") { Task { await vm.uninstallHost(browser) } }
                            .disabled(busy)
                    } else {
                        Button("Install Host") { Task { await vm.installHost(browser) } }
                            .disabled(busy)
                    }
                    Button("Reveal Extension Folder") { vm.revealExtension(browser) }
                        .disabled(vm.extensionDirectory(browser) == nil)
                        .help(vm.extensionDirectory(browser) == nil ? "This build doesn't include the bundled extension" : "Show the unpacked extension in Finder")
                }
            }
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                ForEach(Array(BrowserIntegrationViewModel.instructions(for: browser).enumerated()), id: \.offset) { i, step in
                    Text("\(i + 1). \(step)")
                        .font(Typography.caption)
                        .foregroundStyle(Palette.secondaryLabel)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(Spacing.l)
        .background(Palette.controlBackground, in: RoundedRectangle(cornerRadius: Radius.m))
        .overlay(RoundedRectangle(cornerRadius: Radius.m).strokeBorder(Palette.separator))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(browser.displayName)
    }
}

/// Media reported by the browser extensions.
struct DetectedMediaSection: View {
    let model: AppModel
    let vm: BrowserIntegrationViewModel

    var body: some View {
        let media = vm.media
        VStack(alignment: .leading, spacing: Spacing.s) {
            SectionHeader("Detected Media", subtitle: model.settings.browser.detectMedia ? "Videos and audio found on pages you visit"
                                                                                       : "Media detection is off in Settings > Browser") {
                Button("Clear") { Task { await vm.clearMedia() } }
                    .disabled(media.isEmpty)
                    .controlSize(.small)
            }
            if media.isEmpty {
                Text("No media detected yet.")
                    .font(Typography.secondary)
                    .foregroundStyle(Palette.secondaryLabel)
                    .padding(Spacing.m)
            } else {
                VStack(spacing: 0) {
                    ForEach(media) { candidate in
                        HStack(spacing: Spacing.m) {
                            Image(systemName: candidate.kind == .directAudio ? "music.note" : "film")
                                .foregroundStyle(Palette.secondaryLabel)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: Spacing.xxs) {
                                Text(candidate.pageTitle ?? candidate.url.lastPathComponent).lineLimit(1)
                                Text("\(candidate.kind.rawValue.uppercased()) · \(candidate.url.host ?? "")\(candidate.sizeBytes.map { " · " + Formatting.bytes($0) } ?? "")")
                                    .font(Typography.caption)
                                    .foregroundStyle(Palette.secondaryLabel)
                            }
                            Spacer()
                            Text(candidate.detectedAt, style: .relative)
                                .font(Typography.caption)
                                .foregroundStyle(Palette.secondaryLabel)
                            Button("Download…") { model.coordinator.present(.media(candidate)) }
                                .controlSize(.small)
                        }
                        .padding(.horizontal, Spacing.m)
                        .padding(.vertical, Spacing.s)
                        Divider()
                    }
                }
                .background(Palette.controlBackground, in: RoundedRectangle(cornerRadius: Radius.m))
            }
        }
    }
}
