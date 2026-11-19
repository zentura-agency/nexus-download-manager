import SwiftUI
import UniformTypeIdentifiers
import NexusCore

/// Root view of the main window: sidebar navigation, detail content, sheets, confirmation
/// dialogs, error banners and window-wide drag and drop.
struct MainView: View {
    let model: AppModel

    var body: some View {
        @Bindable var coordinator = model.coordinator
        NavigationSplitView {
            SidebarView(model: model)
                .navigationSplitViewColumnWidth(min: 200, ideal: 230, max: 320)
        } detail: {
            DetailRouter(model: model, selection: coordinator.selection)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Palette.windowBackground)
        }
        .background(Palette.windowBackground)
        .overlay(alignment: .bottom) {
            BannerStack(coordinator: coordinator) { action in
                switch action {
                case .addDownload(let url): model.presentAddDownload(url: url, referrer: nil, fileName: nil)
                }
            }
        }
        .onDrop(of: DropSupport.acceptedTypes, isTargeted: nil) { providers in
            DropSupport.handle(providers, model: model)
        }
        .sheet(item: $coordinator.sheet, onDismiss: { coordinator.sheetDidDismiss() }) { sheet in
            SheetRouter(model: model, sheet: sheet)
        }
        .confirmationDialog(coordinator.pendingDeletion?.title ?? "Delete?",
                            isPresented: Binding(get: { coordinator.pendingDeletion != nil },
                                                 set: { if !$0 { coordinator.pendingDeletion = nil } }),
                            titleVisibility: .visible,
                            presenting: coordinator.pendingDeletion) { request in
            Button(request.deleteFiles ? "Delete" : "Remove", role: .destructive) {
                Task { await model.confirmDeletion(request) }
            }
            Button("Cancel", role: .cancel) { coordinator.pendingDeletion = nil }
        } message: { request in
            Text(request.message)
        }
        .background {
            ScheduledActionHost(model: model)
        }
    }
}

/// Chooses the detail screen for the sidebar selection.
struct DetailRouter: View {
    let model: AppModel
    let selection: SidebarItem?

    var body: some View {
        switch selection {
        case .dashboard:
            DashboardView(model: model)
        case .downloads(let filter):
            DownloadsScreen(model: model, scope: .status(filter))
        case .category(let id):
            DownloadsScreen(model: model, scope: .category(id))
        case .manageCategories:
            CategoriesView(model: model)
        case .torrents(let filter):
            TorrentsScreen(model: model, filter: filter)
        case .scheduler:
            SchedulerView(model: model)
        case .statistics:
            StatisticsView(model: model)
        case .browserIntegration:
            BrowserIntegrationView(model: model)
        case nil:
            EmptyStateView("Nothing Selected", systemImage: "sidebar.left",
                           message: "Choose a section in the sidebar.")
        }
    }
}

/// Sidebar with sections and count badges.
struct SidebarView: View {
    let model: AppModel

    var body: some View {
        @Bindable var coordinator = model.coordinator
        let counts = model.sidebarCounts
        List(selection: $coordinator.selection) {
            row(.dashboard, counts: counts)
            Section("Downloads") {
                ForEach(DownloadFilter.allCases, id: \.self) { row(.downloads($0), counts: counts) }
            }
            Section("Categories") {
                ForEach(model.categories) { row(.category($0.id), counts: counts) }
                row(.manageCategories, counts: counts)
            }
            Section("BitTorrent") {
                ForEach(TorrentFilter.allCases, id: \.self) { row(.torrents($0), counts: counts) }
            }
            Section("Tools") {
                row(.scheduler, counts: counts)
                row(.statistics, counts: counts)
                row(.browserIntegration, counts: counts)
                SettingsLink {
                    Label("Settings", systemImage: "gearshape")
                }
                .accessibilityHint("Opens the Settings window")
            }
        }
        .listStyle(.sidebar)
        .accessibilityLabel("Sidebar")
    }

    private func row(_ item: SidebarItem, counts: SidebarCounts) -> some View {
        let title = item.title(categories: model.categories)
        let count = counts.count(for: item)
        return Label(title, systemImage: item.symbolName(categories: model.categories))
            .badge(count ?? 0)
            .tag(item)
            .accessibilityLabel(count.map { "\(title), \($0) items" } ?? title)
    }
}

/// Stack of non-blocking banners.
struct BannerStack: View {
    let coordinator: AppCoordinator
    var onAction: (BannerAction) -> Void = { _ in }

    var body: some View {
        VStack(spacing: Spacing.s) {
            ForEach(coordinator.banners) { banner in
                BannerView(banner: banner, onAction: { action in
                    coordinator.dismissBanner(banner.id)
                    onAction(action)
                }, onDismiss: { coordinator.dismissBanner(banner.id) })
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .padding(Spacing.l)
        .frame(maxWidth: 560)
        .animation(.snappy, value: coordinator.banners)
    }
}

struct BannerView: View {
    let banner: BannerMessage
    var onAction: (BannerAction) -> Void = { _ in }
    let onDismiss: () -> Void

    private var tone: StatusTone {
        switch banner.style {
        case .error: return .error
        case .info: return .info
        case .success: return .success
        }
    }

    private var symbol: String {
        switch banner.style {
        case .error: return "exclamationmark.octagon.fill"
        case .info: return "info.circle.fill"
        case .success: return "checkmark.circle.fill"
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: Spacing.s) {
            Image(systemName: symbol)
                .foregroundStyle(tone.color)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(banner.title).font(Typography.body.weight(.semibold))
                Text(banner.message)
                    .font(Typography.secondary)
                    .foregroundStyle(Palette.secondaryLabel)
                    .lineLimit(4)
                    .textSelection(.enabled)
            }
            Spacer(minLength: Spacing.s)
            if let action = banner.action {
                Button(action.title) { onAction(action) }
                    .controlSize(.small)
            }
            Button(action: onDismiss) {
                Image(systemName: "xmark")
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Dismiss")
        }
        .padding(Spacing.m)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: Radius.m))
        .overlay(RoundedRectangle(cornerRadius: Radius.m).strokeBorder(Palette.separator))
        .shadow(radius: 6, y: 2)
        .accessibilityElement(children: .contain)
    }
}

/// Window-wide drag and drop: URLs, `.torrent` files, magnet links and text.
@MainActor
enum DropSupport {
    static let acceptedTypes: [UTType] = [.fileURL, .url, .plainText, .utf8PlainText]

    static func handle(_ providers: [NSItemProvider], model: AppModel) -> Bool {
        let usable = providers.filter { $0.canLoadObject(ofClass: URL.self) || $0.canLoadObject(ofClass: String.self) }
        guard !usable.isEmpty else { return false }
        Task {
            var urls: [URL] = []
            var texts: [String] = []
            for provider in usable {
                if provider.canLoadObject(ofClass: URL.self), let url = await loadURL(provider) {
                    urls.append(url)
                } else if let text = await loadText(provider) {
                    texts.append(text)
                }
            }
            if !urls.isEmpty { model.handleOpen(urls: urls) }
            for text in texts { model.handleDroppedText(text) }
        }
        return true
    }

    private static func loadURL(_ provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { continuation in
            _ = provider.loadObject(ofClass: URL.self) { url, error in
                if let error { NexusLog.ui.error("Drop URL load failed: \(error.localizedDescription, privacy: .public)") }
                continuation.resume(returning: url)
            }
        }
    }

    private static func loadText(_ provider: NSItemProvider) async -> String? {
        await withCheckedContinuation { continuation in
            _ = provider.loadObject(ofClass: String.self) { text, error in
                if let error { NexusLog.ui.error("Drop text load failed: \(error.localizedDescription, privacy: .public)") }
                continuation.resume(returning: text)
            }
        }
    }
}
