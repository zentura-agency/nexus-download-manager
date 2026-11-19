import SwiftUI
import NexusCore

/// Categories management: built-in and user categories with add/edit/delete.
struct CategoriesView: View {
    let model: AppModel
    @ViewState private var vm: CategoriesViewModel

    init(model: AppModel) {
        self.model = model
        _vm = ViewState(initialValue: CategoriesViewModel(model: model))
    }

    var body: some View {
        Group {
            if model.loadState != .loaded {
                LoadingStateView(message: "Loading categories…")
            } else {
                List(selection: $vm.selection) {
                    Section("Built-in") {
                        ForEach(vm.builtIn) { CategoryRow(category: $0, count: vm.downloadCount(for: $0)).tag(Optional($0.id)) }
                    }
                    Section("Custom") {
                        if vm.custom.isEmpty {
                            Text("No custom categories. Create one to sort files by your own extensions and folder.")
                                .font(Typography.caption)
                                .foregroundStyle(Palette.secondaryLabel)
                        }
                        ForEach(vm.custom) { CategoryRow(category: $0, count: vm.downloadCount(for: $0)).tag(Optional($0.id)) }
                    }
                }
                .listStyle(.inset)
                .contextMenu(forSelectionType: Int64?.self) { ids in
                    if let id = ids.first ?? nil, let c = model.categories.first(where: { $0.id == id }) {
                        Button("Edit…") { model.coordinator.present(.categoryEditor(c)) }
                        Button("Delete", role: .destructive) { Task { await vm.delete(c) } }
                            .disabled(c.isBuiltIn)
                    }
                } primaryAction: { ids in
                    if let id = ids.first ?? nil, let c = model.categories.first(where: { $0.id == id }) {
                        model.coordinator.present(.categoryEditor(c))
                    }
                }
            }
        }
        .navigationTitle("Categories")
        .toolbar {
            ToolbarItemGroup {
                Button { model.coordinator.present(.categoryEditor(nil)) } label: {
                    Label("New Category", systemImage: "plus")
                }
                .help("Create a category")
                Button {
                    if let c = vm.selected { model.coordinator.present(.categoryEditor(c)) }
                } label: {
                    Label("Edit", systemImage: "pencil")
                }
                .disabled(vm.selected == nil)
                .help("Edit the selected category")
                Button {
                    if let c = vm.selected { Task { await vm.delete(c) } }
                } label: {
                    Label("Delete", systemImage: "trash")
                }
                .disabled(vm.selected?.isBuiltIn ?? true)
                .help(vm.selected?.isBuiltIn == true ? "Built-in categories can't be deleted" : "Delete the selected category; its downloads move to Others")
            }
        }
    }
}

struct CategoryRow: View {
    let category: DownloadCategory
    let count: Int

    var body: some View {
        HStack(spacing: Spacing.m) {
            Image(systemName: category.symbolName)
                .frame(width: 22)
                .foregroundStyle(Palette.accent)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(category.name).font(Typography.body.weight(.medium))
                Text(category.fileExtensions.isEmpty ? "Everything else" : category.fileExtensions.prefix(12).map { ".\($0)" }.joined(separator: " "))
                    .font(Typography.caption)
                    .foregroundStyle(Palette.secondaryLabel)
                    .lineLimit(1)
                if let dir = category.directory {
                    Text(dir).font(Typography.caption).foregroundStyle(Palette.secondaryLabel).lineLimit(1).truncationMode(.middle)
                }
            }
            Spacer()
            Text("\(count)")
                .font(Typography.numeric)
                .foregroundStyle(Palette.secondaryLabel)
                .accessibilityLabel("\(count) downloads")
        }
        .padding(.vertical, Spacing.xxs)
        .accessibilityElement(children: .combine)
    }
}
