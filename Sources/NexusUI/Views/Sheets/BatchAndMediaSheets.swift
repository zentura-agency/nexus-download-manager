import SwiftUI
import NexusCore

/// Batch Add sheet with live preview of expanded and invalid lines.
struct BatchAddSheet: View {
    let model: AppModel
    @ViewState private var vm: BatchAddViewModel
    @Environment(\.dismiss) private var systemDismiss
    @Environment(\.promptClose) private var promptClose
    private func dismiss() { if let promptClose { promptClose() } else { systemDismiss() } }

    init(model: AppModel, text: String) {
        self.model = model
        _vm = ViewState(initialValue: BatchAddViewModel(model: model, text: text))
    }

    var body: some View {
        let preview = vm.preview
        SheetScaffold(title: "Download Several Links", width: 680) {
            VStack(alignment: .leading, spacing: Spacing.m) {
                Text("Paste one web address per line (a range such as file[01-20].zip becomes 20 links), or the address of a folder page or playlist.")
                    .font(Typography.caption)
                    .foregroundStyle(Palette.dialogSecondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                TextEditor(text: $vm.text)
                    .font(Typography.mono)
                    .frame(height: 90)
                    .overlay(RoundedRectangle(cornerRadius: Radius.s).strokeBorder(Palette.separator))
                    .accessibilityLabel("URLs")
                pageActions
                if !preview.urls.isEmpty {
                    typeChips
                }
                HStack(alignment: .top, spacing: Spacing.l) {
                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        HStack {
                            Text("\(vm.selectedURLs.count) of \(preview.urls.count) link\(preview.urls.count == 1 ? "" : "s") selected")
                                .font(Typography.caption.weight(.semibold))
                            Spacer()
                            Button("All") { vm.selectAll(true) }.controlSize(.small).disabled(preview.urls.isEmpty)
                            Button("None") { vm.selectAll(false) }.controlSize(.small).disabled(preview.urls.isEmpty)
                        }
                        List(Array(preview.urls.prefix(1000).enumerated()), id: \.offset) { _, url in
                            HStack(spacing: Spacing.s) {
                                Toggle(isOn: Binding(get: { vm.isSelected(url) }, set: { _ in vm.toggle(url) })) { EmptyView() }
                                    .toggleStyle(.checkbox)
                                    .labelsHidden()
                                    .accessibilityLabel(PageLinkExtractor.fileName(of: url))
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(PageLinkExtractor.fileName(of: url).isEmpty ? url.absoluteString : PageLinkExtractor.fileName(of: url))
                                        .lineLimit(1).truncationMode(.middle)
                                    Text(url.host ?? "").font(Typography.caption).foregroundStyle(Palette.dialogSecondaryText).lineLimit(1)
                                }
                                .help(url.absoluteString)
                            }
                            .contentShape(Rectangle())
                            .onTapGesture { vm.toggle(url) }
                        }
                        .frame(height: 170)
                        if preview.urls.count > 1000 {
                            Text("…and \(preview.urls.count - 1000) more (all selected)")
                                .font(Typography.caption)
                                .foregroundStyle(Palette.dialogSecondaryText)
                        }
                    }
                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        Text("\(preview.invalid.count) invalid line\(preview.invalid.count == 1 ? "" : "s")")
                            .font(Typography.caption.weight(.semibold))
                            .foregroundStyle(preview.invalid.isEmpty ? Palette.dialogSecondaryText : StatusTone.error.color)
                        List(Array(preview.invalid.prefix(200).enumerated()), id: \.offset) { _, line in
                            Text(line).font(Typography.monoCaption).lineLimit(1)
                        }
                        .frame(height: 170)
                    }
                    .frame(width: 200)
                }
                Form {
                    HStack {
                        LabeledContent("Save to") {
                            Text(vm.targetDirectory ?? "Default folder")
                                .lineLimit(1).truncationMode(.middle)
                                .foregroundStyle(Palette.dialogSecondaryText)
                        }
                        Button("Choose…") { Task { await vm.chooseDestination() } }
                    }
                    HStack {
                        Toggle("In a folder named", isOn: $vm.useSubfolder)
                        TextField("Folder name", text: $vm.subfolderName, prompt: Text("Folder name"))
                            .labelsHidden()
                            .disabled(!vm.useSubfolder)
                    }
                    Picker("Queue", selection: $vm.queueID) {
                        Text("Default (\(model.queueName(nil)))").tag(Int64?.none)
                        ForEach(model.queues.filter { !$0.isDefault }) { Text($0.name).tag(Int64?.some($0.id)) }
                    }
                    Toggle("Start now", isOn: $vm.startNow)
                }
                .formStyle(.grouped)
                .frame(height: 190)
                if preview.urls.count > BatchAddViewModel.maxURLs {
                    Text("A batch can contain at most \(BatchAddViewModel.maxURLs) URLs.")
                        .foregroundStyle(StatusTone.error.color)
                }
                let risky = vm.riskyLinks
                if !risky.isEmpty {
                    Label("\(risky.count) selected link\(risky.count == 1 ? " is a program" : "s are programs") from sites you haven't downloaded from before, over http or from an IP address. Untick the ones you don't trust.",
                          systemImage: "exclamationmark.shield.fill")
                        .font(Typography.caption)
                        .foregroundStyle(StatusTone.warning.color)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let error = vm.submitError {
                    Text(error).foregroundStyle(StatusTone.error.color)
                }
            }
        } footer: {
            Spacer()
            Button("Cancel", role: .cancel) { dismiss() }
                .keyboardShortcut(.cancelAction)
            Button("Add \(vm.selectedURLs.count)") {
                Task { if await vm.submit() { dismiss() } }
            }
            .keyboardShortcut(.defaultAction)
            .disabled(!vm.canSubmit)
        }
        .alert("Add these programs anyway?", isPresented: $vm.askRiskConfirmation) {
            Button("Add Anyway", role: .destructive) {
                vm.riskConfirmed = true
                Task { if await vm.submit() { dismiss() } }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(vm.riskyLinks.prefix(5).map { PageLinkExtractor.fileName(of: $0.url) + " \u{2014} " + ($0.assessment.reasons.first ?? "") }
                .joined(separator: "\n") + "\n\nPrograms from unknown sites can harm your Mac. macOS checks each file again when you open it.")
        }
    }

    /// One page address: list its files, or read its videos; a playlist or video page opens the picker.
    @ViewBuilder
    private var pageActions: some View {
        if let site = vm.singleSitePage {
            HStack(spacing: Spacing.s) {
                Label("A video or playlist page: the picker shows its qualities or videos.", systemImage: "play.rectangle")
                    .font(Typography.caption).foregroundStyle(Palette.dialogSecondaryText)
                Spacer()
                Button("Open in Video Picker") { openPicker(site) }.controlSize(.small)
            }
        } else if let page = vm.singlePage {
            HStack(spacing: Spacing.s) {
                Label("A web page: Nexus can list the files it links to, or read its videos.", systemImage: "doc.text.magnifyingglass")
                    .font(Typography.caption).foregroundStyle(Palette.dialogSecondaryText)
                Spacer()
                if vm.grabState == .grabbing { ProgressView().controlSize(.small) }
                Button("Find Files on This Page") { Task { await vm.grabLinks() } }
                    .controlSize(.small)
                    .disabled(vm.grabState == .grabbing)
                Button("Find Videos on This Page") {
                    if let match = SitePageClassifier.pageForSiteEngine(page) { openPicker(match.canonicalURL) }
                }
                .controlSize(.small)
            }
        }
        switch vm.grabState {
        case .done(let count):
            Label("Found \(count) file\(count == 1 ? "" : "s") on \(vm.grabbedPage?.host ?? "the page"). Untick the ones you don't want.", systemImage: "checkmark.circle")
                .font(Typography.caption).foregroundStyle(StatusTone.success.color)
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle")
                .font(Typography.caption).foregroundStyle(StatusTone.error.color)
                .fixedSize(horizontal: false, vertical: true)
        default:
            EmptyView()
        }
    }

    /// File types in the list as switches ("MP4 · 9").
    private var typeChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Spacing.xs) {
                ForEach(vm.typeCounts, id: \.ext) { type in
                    Toggle(isOn: Binding(get: { vm.isTypeSelected(type.ext) }, set: { vm.setType(type.ext, selected: $0) })) {
                        Text("\(type.ext.uppercased()) \u{00b7} \(type.count)").font(Typography.caption)
                    }
                    .toggleStyle(.button)
                    .controlSize(.small)
                }
            }
        }
    }

    private func openPicker(_ url: URL) {
        let model = self.model
        let inPrompt = promptClose != nil
        dismiss()
        Task {
            if !inPrompt { try? await Task.sleep(nanoseconds: 350_000_000) }
            model.openSitePage(url, asPrompt: inPrompt)
        }
    }
}

/// Media sheet: choose a rendition of detected media.
struct MediaSheet: View {
    /// "3840×2160" — plain digits; an interpolated Text literal would be locale-formatted as "3,840" (B15).
    nonisolated static func resolutionText(width: Int?, height: Int?) -> String {
        guard let width, let height else { return "—" }
        return String(width) + "×" + String(height)
    }

    /// "14998 kbps", plain digits (B15).
    nonisolated static func bitrateText(_ bandwidth: Int?) -> String {
        guard let bandwidth else { return "—" }
        return String(bandwidth / 1000) + " kbps"
    }

    /// Window title in plain words (B18).
    nonisolated static func sheetTitle(_ kind: MediaKind) -> String {
        kind == .directAudio ? "Download Audio" : "Download Video"
    }

    /// "H.264 / AAC" from RFC 6381 codec strings ("avc1.64001f,mp4a.40.2"); "—" when unknown.
    nonisolated static func formatText(_ codecs: String?) -> String {
        guard let codecs, !codecs.isEmpty else { return "—" }
        var names: [String] = []
        for raw in codecs.split(separator: ",") {
            let c = raw.trimmingCharacters(in: .whitespaces).lowercased()
            let name: String
            switch true {
            case c.hasPrefix("avc"): name = "H.264"
            case c.hasPrefix("hvc"), c.hasPrefix("hev"): name = "HEVC"
            case c.hasPrefix("av01"): name = "AV1"
            case c.hasPrefix("vp09"), c == "vp9": name = "VP9"
            case c.hasPrefix("vp8"): name = "VP8"
            case c.hasPrefix("mp4a"): name = "AAC"
            case c.hasPrefix("opus"): name = "Opus"
            case c.hasPrefix("ac-3"): name = "Dolby Digital"
            case c.hasPrefix("ec-3"): name = "Dolby Digital Plus"
            case c.hasPrefix("flac"): name = "FLAC"
            case c.hasPrefix("mp3"), c == "mp4a.40.34": name = "MP3"
            default: name = String(raw).trimmingCharacters(in: .whitespaces)
            }
            if !names.contains(name) { names.append(name) }
        }
        return names.joined(separator: " / ")
    }

    /// Wide enough for "14998 kbps" in the numeric font (U9).
    nonisolated static let bitrateColumnWidth: CGFloat = 92

    nonisolated static let singleQualityNote =
        "This link is one quality of the video, so its resolution isn't known. To choose a quality, "
        + "open the entry “Video – choose quality” in the Nexus button on the page."

    /// True when the only row is a single HLS media playlist (no list of qualities).
    nonisolated static func isSingleQualityStream(_ variants: [MediaVariant]) -> Bool {
        variants.count == 1 && variants[0].id == "hls-media"
    }

    /// Plain-language title and text for a failed inspection (U5).
    nonisolated static func friendlyFailure(_ message: String) -> (title: String, icon: String, message: String) {
        if message.localizedCaseInsensitiveContains("live stream") {
            return ("This Is a Live Broadcast", "dot.radiowaves.left.and.right",
                    "Live video has no end, so it can't be saved as a file. Once the broadcast is over, "
                    + "a recording (if the site offers one) can be downloaded.")
        }
        return ("Couldn't Read This Video", "exclamationmark.triangle", message)
    }

    static func kindLabel(_ kind: MediaKind) -> String {
        switch kind {
        case .hls: return "HLS"
        case .dash: return "DASH"
        case .directVideo: return "Video"
        case .directAudio: return "Audio"
        case .sitePage: return "Site Video"
        }
    }

    let model: AppModel
    @ViewState private var vm: MediaSheetViewModel
    @Environment(\.dismiss) private var systemDismiss
    @Environment(\.promptClose) private var promptClose
    private func dismiss() { if let promptClose { promptClose() } else { systemDismiss() } }

    init(model: AppModel, candidate: MediaCandidate) {
        self.model = model
        _vm = ViewState(initialValue: MediaSheetViewModel(model: model, candidate: candidate))
    }

    var body: some View {
        SheetScaffold(title: Self.sheetTitle(vm.candidate.kind), width: 600) {
            VStack(alignment: .leading, spacing: Spacing.m) {
                Text(vm.heading).font(Typography.sectionTitle).lineLimit(2)
                // Site pages show their canonical address (only the video's id, nothing secret).
                Text(vm.candidate.kind == .sitePage ? vm.candidate.url.absoluteString : URLValidator.redacted(vm.candidate.url))
                    .font(Typography.monoCaption)
                    .foregroundStyle(Palette.dialogSecondaryText)
                    .lineLimit(1).truncationMode(.middle)
                content
                    .frame(height: vm.playlistInfo == nil ? 240 : 330)
            }
        } footer: {
            Button("Reload Qualities") { Task { await vm.load() } }
                .disabled(vm.state == .loading || vm.state == .installing || vm.state == .needsInstall || vm.isWaitingForGitHub
                          || vm.isInstallFailed)
            Spacer()
            Button("Cancel", role: .cancel) { dismiss() }
                .keyboardShortcut(.cancelAction)
            if vm.state == .needsInstall {
                Button("Install and Continue") { vm.startInstall() }
                    .keyboardShortcut(.defaultAction)
            } else if vm.isInstallFailed {
                // Runs the same fully verified install again.
                Button("Try Again") { vm.startInstall() }
                    .keyboardShortcut(.defaultAction)
            } else if vm.playlistInfo != nil {
                let count = vm.selectedPlaylistEntries.count
                Button(vm.playlistMode == .audio ? "Download \(count) Audio File\(count == 1 ? "" : "s")"
                                                 : "Download \(count) Video\(count == 1 ? "" : "s")") {
                    Task { if await vm.downloadPlaylist() { dismiss() } }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(count == 0 || vm.isSubmitting)
            } else {
                Button("Download") {
                    Task { if await vm.download() { dismiss() } }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!canDownload || vm.isSubmitting)
            }
        }
        .task { await vm.load() }
        .onDisappear { vm.cancelInstall() }
    }

    private var canDownload: Bool {
        if vm.siteInfo != nil { return vm.selectedSiteRow != nil }
        return vm.selectedVariant != nil
    }

    @ViewBuilder
    private var content: some View {
        switch vm.state {
        case .loading:
            LoadingStateView(message: vm.candidate.kind == .sitePage ? "Reading the video page…" : "Inspecting media…")
        case .needsInstall:
            SiteInstallNotice()
        case .installing:
            LoadingStateView(message: "Downloading and checking yt-dlp, Deno and ffmpeg…")
        case .waitingForGitHub(let message):
            EmptyStateView("Waiting for GitHub", systemImage: "clock.arrow.circlepath", message: message)
        case .playlist(let info):
            SitePlaylistPicker(vm: vm, info: info)
        case .installFailed(let message):
            EmptyStateView("Couldn't Install Site Video Support", systemImage: "exclamationmark.triangle",
                           message: message + " Choose Try Again to retry.")
        case .site(let info):
            SiteQualityPicker(vm: vm, info: info)
        case .protected:
            EmptyStateView("Protected Media", systemImage: "lock.shield", message: MediaSheetViewModel.protectedMessage)
        case .failed(let message):
            let friendly = Self.friendlyFailure(message)
            if vm.canRetryWithSession {
                EmptyStateView(friendly.title, systemImage: friendly.icon, message: friendly.message,
                               actionTitle: "Retry Using My Browser Session") {
                    Task { await vm.loadSite(useSession: true) }
                }
            } else {
                EmptyStateView(friendly.title, systemImage: friendly.icon, message: friendly.message)
            }
        case .loaded(let variants) where variants.isEmpty:
            EmptyStateView("No Renditions", systemImage: "film", message: "No downloadable renditions were found.")
        case .loaded(let variants):
            VStack(alignment: .leading, spacing: Spacing.s) {
            if Self.isSingleQualityStream(variants) {
                // B21: a single-quality playlist has no resolution or bitrate to show.
                Label(Self.singleQualityNote, systemImage: "info.circle")
                    .font(Typography.caption)
                    .foregroundStyle(Palette.dialogSecondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Table(variants, selection: $vm.selectedVariantID) {
                TableColumn("Quality") { v in
                    Text(v.resolutionLabel ?? v.label).lineLimit(1).help(v.label)
                }
                .width(min: 110) // the only flexible column: absorbs spare width, so no horizontal scroller (B4)
                TableColumn("Resolution") { v in
                    Text(verbatim: Self.resolutionText(width: v.width, height: v.height)).font(Typography.numeric)
                }
                .width(80)
                TableColumn("Bitrate") { v in
                    Text(verbatim: Self.bitrateText(v.bandwidth)).font(Typography.numeric)
                }
                .width(Self.bitrateColumnWidth)
                TableColumn("Format") { v in Text(verbatim: Self.formatText(v.codecs)).lineLimit(1).help(v.codecs ?? "") }
                    .width(85)
                TableColumn("Approx. Size") { v in Text(Formatting.bytes(v.estimatedSizeBytes)).font(Typography.numeric) }
                    .width(70)

            }
            }
        }
    }
}


/// First-use notice for site videos: what is installed, from where, and the terms (spec section 3).
struct SiteInstallNotice: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.s) {
                Label("Install site video support", systemImage: "square.and.arrow.down.on.square")
                    .font(Typography.sectionTitle)
                Text(MediaSheetViewModel.siteNotice)
                    .fixedSize(horizontal: false, vertical: true)
                Text(MediaSheetViewModel.siteTermsNotice)
                    .font(Typography.caption)
                    .foregroundStyle(Palette.dialogSecondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// Video | Audio choice and the list of qualities read by the site engine.
struct SiteQualityPicker: View {
    @Bindable var vm: MediaSheetViewModel
    let info: SiteMediaInfo

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            HStack {
                Picker("Download", selection: Binding(get: { vm.siteMode }, set: { vm.setSiteMode($0) })) {
                    Text("Video").tag(SiteFormatRow.Mode.video)
                    Text("Audio only").tag(SiteFormatRow.Mode.audio)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 220)
                Spacer()
                Text(info.site.displayName).font(Typography.caption).foregroundStyle(Palette.dialogSecondaryText)
            }
            ForEach(info.notices, id: \.self) { notice in
                Label(notice, systemImage: "info.circle")
                    .font(Typography.caption)
                    .foregroundStyle(Palette.dialogSecondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if info.additionalItemCount > 0 {
                // A post with several videos (carousel, multi-video post): list them all.
                Button("Choose from All \(info.additionalItemCount + 1) Items\u{2026}") { Task { await vm.loadPlaylist() } }
                    .controlSize(.small)
            }
            if vm.siteRows.isEmpty {
                EmptyStateView("Nothing to Download", systemImage: "film",
                               message: vm.siteMode == .video ? "This page has no downloadable video." : "This page has no downloadable audio.")
            } else {
                List(vm.siteRows, selection: Binding(get: { vm.selectedSiteRowID }, set: { id in
                    if let id, vm.siteRows.first(where: { $0.id == id })?.isAvailable == true { vm.selectedSiteRowID = id }
                })) { row in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(row.label)
                            Text(row.isAvailable ? row.detail : (row.unavailableReason ?? row.detail))
                                .font(Typography.caption)
                                .foregroundStyle(Palette.dialogSecondaryText)
                        }
                        Spacer()
                        Text(Formatting.bytes(row.sizeBytes)).font(Typography.numeric)
                    }
                    .opacity(row.isAvailable ? 1 : 0.45)
                    .tag(row.id)
                }
            }
        }
    }
}


/// Videos of a playlist, channel or page with several videos: which ones, video or audio, quality.
struct SitePlaylistPicker: View {
    @Bindable var vm: MediaSheetViewModel
    let info: SitePlaylistInfo

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            HStack(spacing: Spacing.s) {
                Picker("Download", selection: $vm.playlistMode) {
                    Text("Video").tag(SiteFormatRow.Mode.video)
                    Text("Audio only").tag(SiteFormatRow.Mode.audio)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 180)
                if vm.playlistMode == .video {
                    Picker("Quality", selection: $vm.playlistQuality) {
                        Text("Best").tag(SiteVideoQuality.best)
                        ForEach([SiteVideoQuality.p2160, .p1440, .p1080, .p720, .p480], id: \.self) { q in
                            Text("Up to \(q.rawValue)p").tag(q)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 130)
                    .accessibilityLabel("Video quality")
                } else {
                    Picker("Format", selection: $vm.playlistAudioFormat) {
                        Text("M4A (AAC)").tag(SiteAudioFormat.m4a)
                        Text("MP3").tag(SiteAudioFormat.mp3)
                    }
                    .labelsHidden()
                    .frame(width: 130)
                    .accessibilityLabel("Audio format")
                }
                Spacer()
                Text(summary).font(Typography.caption).foregroundStyle(Palette.dialogSecondaryText)
            }
            HStack(spacing: Spacing.s) {
                TextField("Filter", text: $vm.playlistFilter, prompt: Text("Filter by title"))
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 220)
                Button("Select All") { vm.selectAllVisible(true) }.controlSize(.small)
                Button("Select None") { vm.selectAllVisible(false) }.controlSize(.small)
                Spacer()
                Toggle("Folder named after the playlist", isOn: $vm.playlistUseFolder)
                    .toggleStyle(.checkbox)
                    .font(Typography.caption)
            }
            List(vm.visiblePlaylistEntries) { entry in
                HStack(spacing: Spacing.s) {
                    Toggle(isOn: Binding(get: { vm.playlistSelection.contains(entry.id) },
                                         set: { _ in vm.togglePlaylistEntry(entry) })) {
                        EmptyView()
                    }
                    .toggleStyle(.checkbox)
                    .labelsHidden()
                    .accessibilityLabel(entry.title)
                    Text(verbatim: "\(entry.index)").font(Typography.numeric).foregroundStyle(Palette.dialogSecondaryText)
                        .frame(width: 34, alignment: .trailing)
                    Text(entry.title).lineLimit(1).truncationMode(.tail).help(entry.title)
                    Spacer()
                    Text(Formatting.duration(entry.durationSeconds)).font(Typography.numeric)
                        .foregroundStyle(Palette.dialogSecondaryText)
                }
                .contentShape(Rectangle())
                .onTapGesture { vm.togglePlaylistEntry(entry) }
            }
            if info.skippedCount > 0 || (info.totalCount ?? 0) > info.entries.count + info.skippedCount {
                Label(skippedNote, systemImage: "info.circle")
                    .font(Typography.caption)
                    .foregroundStyle(Palette.dialogSecondaryText)
            }
        }
    }

    private var summary: String {
        let selected = vm.selectedPlaylistEntries.count
        return "\(selected) of \(info.entries.count) selected \u{00b7} \(info.site == .web ? (info.pageURL.host ?? "Web") : info.site.displayName)"
    }

    private var skippedNote: String {
        var parts: [String] = []
        if info.skippedCount > 0 { parts.append("\(info.skippedCount) private, deleted or unsupported item\(info.skippedCount == 1 ? "" : "s") left out") }
        if let total = info.totalCount, total > info.entries.count + info.skippedCount {
            parts.append("the first \(info.entries.count + info.skippedCount) of \(total) are listed")
        }
        return parts.joined(separator: "; ").prefix(1).uppercased() + parts.joined(separator: "; ").dropFirst() + "."
    }
}
