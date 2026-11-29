import SwiftUI
import NexusCore

/// Add Download sheet.
struct AddDownloadSheet: View {
    let model: AppModel
    @ViewState private var vm: AddDownloadViewModel
    @ViewState private var showAdvanced = false
    @Environment(\.dismiss) private var systemDismiss
    @Environment(\.promptClose) private var promptClose
    private func dismiss() { if let promptClose { promptClose() } else { systemDismiss() } }

    init(model: AppModel, prefill: AddDownloadPrefill) {
        self.model = model
        _vm = ViewState(initialValue: AddDownloadViewModel(model: model, prefill: prefill))
    }

    var body: some View {
        SheetScaffold(title: "New Download", width: 560) {
            Form {
                urlSection
                probeSection
                Section {
                    if vm.sitePage != nil {
                        // The quality picker names the file after the video ("<title> [1080p].mp4").
                        LabeledContent("File name") {
                            Text("Named after the video").foregroundStyle(Palette.dialogSecondaryText)
                        }
                    } else {
                        TextField("File name", text: $vm.fileName, prompt: Text("Automatic"))
                    }
                    HStack {
                        LabeledContent("Save to") {
                            Text(vm.destinationEdited ? vm.destination : automaticDestination)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .foregroundStyle(Palette.dialogSecondaryText)
                        }
                        Button("Choose…") { Task { await vm.chooseDestination() } }
                    }
                    Picker("Category", selection: $vm.categoryID) {
                        Text(vm.sitePage != nil ? "Automatic (Videos or Music)" : "Automatic (\(vm.automaticCategory?.name ?? "Others"))")
                            .tag(Int64?.none)
                        ForEach(model.categories) { Text($0.name).tag(Int64?.some($0.id)) }
                    }
                    Picker("Queue", selection: $vm.queueID) {
                        Text("Default (\(model.queueName(nil)))").tag(Int64?.none)
                        ForEach(model.queues.filter { !$0.isDefault }) { Text($0.name).tag(Int64?.some($0.id)) }
                    }
                    if vm.sitePage == nil {
                        // Site videos: the site engine decides how it connects.
                        Stepper(value: $vm.connections, in: 1...32) {
                            LabeledContent("Connections", value: "\(vm.connections)")
                        }
                        .accessibilityValue("\(vm.connections) connections")
                    }
                    Toggle("Start now", isOn: $vm.startNow)
                }
                Section {
                    DisclosureGroup("Advanced", isExpanded: $showAdvanced) {
                        Picker("Priority", selection: $vm.priority) {
                            ForEach(DownloadPriority.allCases, id: \.self) { Text($0.displayName).tag($0) }
                        }
                        TextField("Speed limit", text: $vm.speedLimitText, prompt: Text("Unlimited (e.g. 500 KB)"))
                        if vm.sitePage == nil {
                            // A site video is saved as the site engine delivers it: no checksum or
                            // site credentials apply.
                            TextField("Expected SHA-256", text: $vm.expectedSHA256, prompt: Text("Optional"))
                                .font(Typography.mono)
                            TextField("Username", text: $vm.username, prompt: Text("Optional"))
                                .textContentType(.username)
                            SecureField("Password", text: $vm.password, prompt: Text("Optional"))
                                .textContentType(.password)
                            Text("Credentials are stored in the Keychain only.")
                                .font(Typography.caption)
                                .foregroundStyle(Palette.dialogSecondaryText)
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .frame(minHeight: 420)
            if let message = vm.duplicateMessage {
                Label(message, systemImage: "doc.on.doc")
                    .foregroundStyle(StatusTone.warning.color)
                    .padding(.top, Spacing.s)
            }
            if let error = vm.submitError {
                Label(error, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(StatusTone.error.color)
            }
        } footer: {
            Spacer()
            Button("Cancel", role: .cancel) { dismiss() }
                .keyboardShortcut(.cancelAction)
            if vm.duplicateMessage != nil {
                Button("Add Anyway") { submit(allowDuplicate: true) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!vm.canSubmit)
            } else {
                Button(vm.startNow ? "Download" : "Add") { submit(allowDuplicate: false) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!vm.canSubmit)
            }
        }
        .onAppear { vm.detectClipboard() }
        .alert("Download this file anyway?", isPresented: $vm.askRiskConfirmation) {
            Button("Download Anyway", role: .destructive) {
                vm.riskConfirmed = true
                submit(allowDuplicate: vm.duplicateMessage != nil)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(vm.safety.reasons.joined(separator: "\n") + "\n\nPrograms from unknown sites can harm your Mac. macOS checks the file again when you open it.")
        }
        .task { if vm.probeOnOpen { await vm.probe() } }
    }

    private var automaticDestination: String {
        model.settings.general.organizeByCategory ? "\(vm.destination)/<category>" : vm.destination
    }

    private func submit(allowDuplicate: Bool) {
        Task {
            guard await vm.submit(allowDuplicate: allowDuplicate) else { return }
            openPicker()
        }
    }

    /// "Find Videos on This Page": the site engine reads the page.
    private func findVideos() {
        guard vm.findVideosOnPage() else { return }
        openPicker()
    }

    /// Closes this form; the picker (quality or playlist) opens for `vm.pendingSiteURL`.
    private func openPicker() {
        Task {
            let site = vm.pendingSiteURL
            let options = vm.pendingSiteOptions
            let inPrompt = promptClose != nil
            let model = self.model
            dismiss()
            guard let site else { return }
            // No browser session here: cookies captured for this form belong to the original
            // download (possibly another site or a private window), never to the typed video page.
            if inPrompt {
                model.openSitePage(site, asPrompt: true, options: options)
            } else {
                // Let this sheet finish closing before the quality picker opens in its place.
                try? await Task.sleep(nanoseconds: 350_000_000)
                model.openSitePage(site, options: options)
            }
        }
    }

    private var urlSection: some View {
        Section {
            TextField("URL", text: $vm.urlText, prompt: Text("https://example.com/file.zip"))
                .onSubmit {
                    vm.applyURLDerivedDefaults()
                    // K5: in the browser pop-up the URL is already filled in, so Return means
                    // "Download" (the field would otherwise swallow it). Typing a new URL by
                    // hand (⌘N) keeps Return as "fill in the name".
                    if vm.returnSubmitsFromURLField { submit(allowDuplicate: vm.duplicateMessage != nil) }
                }
                .accessibilityHint("The address of the file to download")
            if let site = vm.sitePage {
                Label("\(site.site.displayName) page: Download shows its video and audio qualities.", systemImage: "play.rectangle")
                    .font(Typography.caption)
                    .foregroundStyle(Palette.dialogSecondaryText)
                if vm.sitePlaylist != nil {
                    Toggle("Download the whole playlist instead", isOn: $vm.wholePlaylist)
                        .font(Typography.caption)
                }
            } else if let list = vm.sitePlaylist {
                Label("\(list.site.displayName) playlist: Download lists its videos to choose from.", systemImage: "list.bullet.rectangle")
                    .font(Typography.caption)
                    .foregroundStyle(Palette.dialogSecondaryText)
            } else if vm.webPage != nil {
                HStack(spacing: Spacing.s) {
                    Label("A web page with a video or a playlist? Nexus's site engine can read it.", systemImage: "sparkle.magnifyingglass")
                        .font(Typography.caption)
                        .foregroundStyle(Palette.dialogSecondaryText)
                    Spacer()
                    Button("Find Videos on This Page") { findVideos() }
                        .controlSize(.small)
                        .disabled(!vm.canSubmit)
                }
            }
            if let clip = vm.clipboardURL {
                HStack {
                    Label("Clipboard contains a link", systemImage: "doc.on.clipboard")
                        .font(Typography.caption)
                    Text(clip).font(Typography.caption).lineLimit(1).truncationMode(.middle)
                        .foregroundStyle(Palette.dialogSecondaryText)
                    Spacer()
                    Button("Use") { vm.useClipboardURL() }
                }
            }
            if !vm.urlText.isEmpty {
                ProblemList(problems: vm.problems)
            }
            let safety = vm.safety
            if safety.level != .none {
                SafetyNotice(assessment: safety) { Task { await vm.trustSite(safety.site) } }
            }
        }
    }

    private var probeSection: some View {
        Section {
            HStack {
                Button {
                    Task { await vm.probe() }
                } label: {
                    Label("Probe", systemImage: "antenna.radiowaves.left.and.right")
                }
                .disabled(vm.parsedURL == nil || vm.isProbing || vm.sitePage != nil)
                .help(vm.sitePage != nil ? "Video pages are read by the site engine: Download shows the qualities and sizes"
                                         : "Ask the server for the size, file name and resume support")
                if vm.isProbing { ProgressView().controlSize(.small) }
                Spacer()
                probeSummary
            }
        }
    }

    @ViewBuilder
    private var probeSummary: some View {
        switch vm.probeState {
        case .idle, .probing:
            EmptyView()
        case .failed(let message):
            Text(message)
                .font(Typography.caption)
                .foregroundStyle(StatusTone.error.color)
                .lineLimit(2)
        case .done(let info):
            HStack(spacing: Spacing.m) {
                Text(Formatting.bytes(info.contentLength))
                Label(info.acceptsRanges ? "Resumable" : "Not resumable",
                      systemImage: info.acceptsRanges ? "checkmark.circle" : "xmark.circle")
                    .foregroundStyle(info.acceptsRanges ? StatusTone.success.color : StatusTone.warning.color)
                if let mime = info.mimeType { Text(mime).foregroundStyle(Palette.dialogSecondaryText) }
            }
            .font(Typography.caption)
        }
    }
}


/// The pre-download safety note: why a file deserves a second look, and "Trust <site>".
struct SafetyNotice: View {
    let assessment: SafetyAssessment
    let trust: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Label(assessment.level == .warning ? "Be careful with this download" : "Worth knowing",
                  systemImage: assessment.level == .warning ? "exclamationmark.shield.fill" : "shield.lefthalf.filled")
                .font(Typography.caption.weight(.semibold))
                .foregroundStyle(assessment.level == .warning ? StatusTone.warning.color : Palette.dialogSecondaryText)
            ForEach(assessment.reasons, id: \.self) { reason in
                Text(reason)
                    .font(Typography.caption)
                    .foregroundStyle(Palette.dialogSecondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !assessment.site.isEmpty {
                Button("Trust \(assessment.site)", action: trust)
                    .controlSize(.small)
                    .help("Don't warn about downloads from \(assessment.site) again (Settings \u{2192} Privacy)")
            }
        }
        .padding(.vertical, Spacing.xs)
        .accessibilityElement(children: .combine)
    }
}
