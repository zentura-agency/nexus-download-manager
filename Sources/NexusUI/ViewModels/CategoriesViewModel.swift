import Foundation
import Observation
import NexusCore

/// Categories management screen.
@MainActor @Observable
final class CategoriesViewModel {
    let model: AppModel
    var selection: Int64?

    init(model: AppModel) {
        self.model = model
    }

    var builtIn: [DownloadCategory] { model.categories.filter(\.isBuiltIn) }
    var custom: [DownloadCategory] { model.categories.filter { !$0.isBuiltIn } }
    var selected: DownloadCategory? { model.categories.first { $0.id == selection } }

    func downloadCount(for category: DownloadCategory) -> Int {
        model.sidebarCounts.categories[category.id] ?? 0
    }

    func delete(_ category: DownloadCategory) async {
        await model.deleteCategory(category)
        if selection == category.id { selection = nil }
    }
}

/// Editable form state for a category.
struct CategoryDraft: Equatable {
    var id: Int64 = 0
    var name = ""
    var symbolName = "folder"
    var extensionsText = ""
    var directory: String?
    var isBuiltIn = false
    var sortOrder = 0

    /// Symbols offered in the editor.
    static let suggestedSymbols = [
        "folder", "app.badge", "film", "music.note", "doc.text", "archivebox", "photo", "book",
        "gamecontroller", "hammer", "paintbrush", "terminal", "externaldrive", "shippingbox", "tray",
    ]

    init(category: DownloadCategory? = nil, nextSortOrder: Int = 100) {
        guard let c = category else {
            sortOrder = nextSortOrder
            return
        }
        id = c.id
        name = c.name
        symbolName = c.symbolName
        extensionsText = c.fileExtensions.joined(separator: ", ")
        directory = c.directory
        isBuiltIn = c.isBuiltIn
        sortOrder = c.sortOrder
    }

    var extensions: [String] { CategoryEditing.parseExtensions(extensionsText) }

    var problems: [String] {
        var p: [String] = []
        if name.trimmingCharacters(in: .whitespaces).isEmpty { p.append("Enter a name.") }
        if symbolName.trimmingCharacters(in: .whitespaces).isEmpty { p.append("Choose a symbol.") }
        return p
    }

    func makeCategory() -> DownloadCategory {
        DownloadCategory(id: id, name: name.trimmingCharacters(in: .whitespaces), symbolName: symbolName,
                         fileExtensions: extensions, directory: directory?.isEmpty == true ? nil : directory,
                         isBuiltIn: isBuiltIn, sortOrder: sortOrder)
    }
}
