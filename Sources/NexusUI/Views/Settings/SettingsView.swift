import SwiftUI
import NexusCore

/// Tabs of the Settings window.
enum SettingsTab: String, CaseIterable, Identifiable, Hashable {
    case general, downloads, network, bittorrent, browser, siteVideo, privacy, advanced
    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return "General"
        case .downloads: return "Downloads"
        case .network: return "Network"
        case .bittorrent: return "BitTorrent"
        case .browser: return "Browser"
        case .siteVideo: return "Site Video"
        case .privacy: return "Privacy"
        case .advanced: return "Advanced"
        }
    }

    var symbolName: String {
        switch self {
        case .general: return "gearshape"
        case .downloads: return "arrow.down.circle"
        case .network: return "network"
        case .bittorrent: return "point.3.connected.trianglepath.dotted"
        case .browser: return "puzzlepiece.extension"
        case .siteVideo: return "play.rectangle"
        case .privacy: return "hand.raised"
        case .advanced: return "slider.horizontal.3"
        }
    }
}

/// The Settings window (⌘,). Every control persists immediately through `SettingsService`.
struct SettingsView: View {
    let model: AppModel
    @ViewState private var vm: SettingsViewModel
    @ViewState private var selection: SettingsTab
    @Environment(\.openWindow) private var openWindow

    init(model: AppModel, initialTab: SettingsTab = .general) {
        self.model = model
        _vm = ViewState(initialValue: SettingsViewModel(model: model))
        _selection = ViewState(initialValue: initialTab)
    }

    var body: some View {
        TabView(selection: $selection) {
            ForEach(SettingsTab.allCases) { tab in
                SettingsTabContent(vm: vm, tab: tab)
                    .tabItem { Label(tab.title, systemImage: tab.symbolName) }
                    .tag(tab)
            }
        }
        .frame(width: 620, height: 560)
        .background(Palette.windowBackground)
        .overlay(alignment: .bottom) {
            BannerStack(coordinator: model.coordinator) { action in
                switch action {
                case .addDownload(let url):
                    openWindow(id: MainWindow.id)
                    model.presentAddDownload(url: url, referrer: nil, fileName: nil)
                }
            }
        }
    }
}

struct SettingsTabContent: View {
    let vm: SettingsViewModel
    let tab: SettingsTab

    var body: some View {
        switch tab {
        case .general: GeneralSettingsTab(vm: vm)
        case .downloads: DownloadSettingsTab(vm: vm)
        case .network: NetworkSettingsTab(vm: vm)
        case .bittorrent: TorrentSettingsTab(vm: vm)
        case .browser: BrowserSettingsTab(vm: vm)
        case .siteVideo: SiteVideoSettingsTab(vm: vm)
        case .privacy: PrivacySettingsTab(vm: vm)
        case .advanced: AdvancedSettingsTab(vm: vm)
        }
    }
}

/// Text field that commits to its binding on Return or when focus leaves (not on every keystroke).
struct CommitTextField: View {
    let title: String
    var prompt: String?
    @Binding var value: String
    @ViewState private var text = ""
    @FocusState private var focused: Bool

    init(_ title: String, value: Binding<String>, prompt: String? = nil) {
        self.title = title
        self.prompt = prompt
        _value = value
    }

    var body: some View {
        TextField(title, text: $text, prompt: prompt.map { Text($0) })
            .focused($focused)
            .onSubmit(commit)
            .onChange(of: focused) { _, isFocused in if !isFocused { commit() } }
            .onAppear { text = value }
            .onChange(of: value) { _, newValue in if !focused { text = newValue } }
    }

    private func commit() {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed != value { value = trimmed }
    }
}

/// Bytes-per-second limit edited in KB/s (0 = unlimited).
struct RateLimitField: View {
    let title: String
    @Binding var bytesPerSecond: Int64

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: Spacing.xs) {
                TextField(title, value: Binding(get: { bytesPerSecond / 1024 },
                                                set: { bytesPerSecond = max(0, $0) * 1024 }),
                          format: .number)
                    .labelsHidden()
                    .multilineTextAlignment(.trailing)
                    .frame(width: 90)
                Text("KB/s").foregroundStyle(Palette.secondaryLabel)
            }
        }
        .help("0 means unlimited")
        .accessibilityValue(bytesPerSecond == 0 ? "Unlimited" : Formatting.speed(Double(bytesPerSecond)))
    }
}

/// Integer field with an inline stepper.
struct NumberStepperField: View {
    let title: String
    @Binding var value: Int
    let range: ClosedRange<Int>
    var step: Int = 1

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: Spacing.xs) {
                TextField(title, value: Binding(get: { value }, set: { value = min(range.upperBound, max(range.lowerBound, $0)) }),
                          format: .number.grouping(.never))
                    .labelsHidden()
                    .multilineTextAlignment(.trailing)
                    .frame(width: 70)
                Stepper(title, value: $value, in: range, step: step)
                    .labelsHidden()
            }
        }
        .accessibilityValue("\(value)")
    }
}

/// Footnote explaining why a control is disabled.
struct DisabledReason: View {
    let text: String
    var body: some View {
        Label(text, systemImage: "info.circle")
            .font(Typography.caption)
            .foregroundStyle(Palette.secondaryLabel)
    }
}
