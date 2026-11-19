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
        SheetScaffold(title: "Batch Download", width: 640) {
            VStack(alignment: .leading, spacing: Spacing.m) {
                Text("One URL per line. Ranges such as file[01-20].zip are expanded.")
                    .font(Typography.caption)
                    .foregroundStyle(Palette.secondaryLabel)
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
                                .foregroundStyle(Palette.secondaryLabel)
                        }
                    }
                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        Text("\(preview.invalid.count) invalid line\(preview.invalid.count == 1 ? "" : "s")")
                            .font(Typography.caption.weight(.semibold))
                            .foregroundStyle(preview.invalid.isEmpty ? Palette.secondaryLabel : StatusTone.error.color)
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
                                .foregroundStyle(Palette.secondaryLabel)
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

    static func kindLabel(_ kind: MediaKind) -> String {
        switch kind {
        case .hls: return "HLS"
        case .dash: return "DASH"
        case .directVideo: return "Video"
        case .directAudio: return "Audio"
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
        SheetScaffold(title: "Download Media", width: 600) {
            VStack(alignment: .leading, spacing: Spacing.m) {
                Text(vm.title).font(Typography.sectionTitle).lineLimit(2)
                Text(URLValidator.redacted(vm.candidate.url))
                    .font(Typography.monoCaption)
                    .foregroundStyle(Palette.secondaryLabel)
                    .lineLimit(1).truncationMode(.middle)
                content
                    .frame(height: 240)
            }
        } footer: {
            Button("Retry") { Task { await vm.load() } }
                .disabled(vm.state == .loading)
            Spacer()
            Button("Cancel", role: .cancel) { dismiss() }
                .keyboardShortcut(.cancelAction)
            Button("Download") {
                Task { if await vm.download() { dismiss() } }
            }
            .keyboardShortcut(.defaultAction)
            .disabled(vm.selectedVariant == nil || vm.isSubmitting)
        }
        .task { await vm.load() }
    }

    @ViewBuilder
    private var content: some View {
        switch vm.state {
        case .loading:
            LoadingStateView(message: "Inspecting media…")
        case .protected:
            EmptyStateView("Protected Media", systemImage: "lock.shield", message: MediaSheetViewModel.protectedMessage)
        case .failed(let message):
            EmptyStateView("Couldn't Inspect Media", systemImage: "exclamationmark.triangle", message: message)
        case .loaded(let variants) where variants.isEmpty:
            EmptyStateView("No Renditions", systemImage: "film", message: "No downloadable renditions were found.")
        case .loaded(let variants):
            Table(variants, selection: $vm.selectedVariantID) {
                TableColumn("Quality") { v in
                    Text(v.resolutionLabel.map { "\($0) · \(Self.kindLabel(v.kind))" } ?? v.label).lineLimit(1).help(v.label)
                }
                .width(min: 110) // the only flexible column: absorbs spare width, so no horizontal scroller (B4)
                TableColumn("Resolution") { v in
                    Text(verbatim: Self.resolutionText(width: v.width, height: v.height)).font(Typography.numeric)
                }
                .width(80)
                TableColumn("Bitrate") { v in
                    Text(verbatim: Self.bitrateText(v.bandwidth)).font(Typography.numeric)
                }
                .width(70)
                TableColumn("Codecs") { v in Text(v.codecs ?? "—").lineLimit(1).help(v.codecs ?? "") }
                    .width(85)
                TableColumn("Est. Size") { v in Text(Formatting.bytes(v.estimatedSizeBytes)).font(Typography.numeric) }
                    .width(70)

            }
        }
    }
}
