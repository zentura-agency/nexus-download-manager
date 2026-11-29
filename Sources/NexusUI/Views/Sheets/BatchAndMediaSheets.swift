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
        SheetScaffold(title: "Download Several Links", width: 640) {
            VStack(alignment: .leading, spacing: Spacing.m) {
                Text("Paste one web address per line. A range such as file[01-20].zip becomes 20 links.")
                    .font(Typography.caption)
                    .foregroundStyle(Palette.dialogSecondaryText)
                TextEditor(text: $vm.text)
                    .font(Typography.mono)
                    .frame(height: 140)
                    .overlay(RoundedRectangle(cornerRadius: Radius.s).strokeBorder(Palette.separator))
                    .accessibilityLabel("URLs")
                HStack(alignment: .top, spacing: Spacing.l) {
                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        Text("\(preview.urls.count) valid URL\(preview.urls.count == 1 ? "" : "s")")
                            .font(Typography.caption.weight(.semibold))
                        List(Array(preview.urls.prefix(200).enumerated()), id: \.offset) { _, url in
                            Text(url.absoluteString).font(Typography.monoCaption).lineLimit(1).truncationMode(.middle)
                        }
                        .frame(height: 140)
                        if preview.urls.count > 200 {
                            Text("…and \(preview.urls.count - 200) more")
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
                        .frame(height: 140)
                    }
                }
                Form {
                    HStack {
                        LabeledContent("Save to") {
                            Text(vm.destinationEdited ? vm.destination : "Default folder")
                                .lineLimit(1).truncationMode(.middle)
                                .foregroundStyle(Palette.dialogSecondaryText)
                        }
                        Button("Choose…") { Task { await vm.chooseDestination() } }
                    }
                    Picker("Queue", selection: $vm.queueID) {
                        Text("Default (\(model.queueName(nil)))").tag(Int64?.none)
                        ForEach(model.queues.filter { !$0.isDefault }) { Text($0.name).tag(Int64?.some($0.id)) }
                    }
                    Toggle("Start now", isOn: $vm.startNow)
                }
                .formStyle(.grouped)
                .frame(height: 150)
                if preview.urls.count > BatchAddViewModel.maxURLs {
                    Text("A batch can contain at most \(BatchAddViewModel.maxURLs) URLs.")
                        .foregroundStyle(StatusTone.error.color)
                }
                if let error = vm.submitError {
                    Text(error).foregroundStyle(StatusTone.error.color)
                }
            }
        } footer: {
            Spacer()
            Button("Cancel", role: .cancel) { dismiss() }
                .keyboardShortcut(.cancelAction)
            Button("Add \(preview.urls.count)") {
                Task { if await vm.submit() { dismiss() } }
            }
            .keyboardShortcut(.defaultAction)
            .disabled(!vm.canSubmit)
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
                    .frame(height: 240)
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
