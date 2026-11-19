import Foundation
import NexusCore

/// Categories, queues, schedules and scheduler confirmations.
extension AppModel {
    // MARK: Categories

    @discardableResult
    func saveCategory(_ category: DownloadCategory) async -> Bool {
        var c = category
        c.name = c.name.trimmingCharacters(in: .whitespacesAndNewlines)
        c.fileExtensions = CategoryEditing.normalizedExtensions(c.fileExtensions)
        guard !c.name.isEmpty else {
            coordinator.report(NexusError.invalidArgument("Category name can't be empty."), context: "Save category")
            return false
        }
        let ok = await perform("Save category") { try await services.categories.save(c) }
        if ok { await reloadCategories() }
        return ok
    }

    func deleteCategory(_ category: DownloadCategory) async {
        guard !category.isBuiltIn else { return }
        if await perform("Delete category", { try await services.categories.delete(id: category.id) }) {
            if coordinator.selection == .category(category.id) { coordinator.selection = .downloads(.all) }
            await reloadCategories()
        }
    }

    // MARK: Queues

    @discardableResult
    func saveQueue(_ queue: DownloadQueueInfo) async -> Bool {
        var q = queue
        q.name = q.name.trimmingCharacters(in: .whitespacesAndNewlines)
        q.maxConcurrent = min(32, max(1, q.maxConcurrent))
        guard !q.name.isEmpty else {
            coordinator.report(NexusError.invalidArgument("Queue name can't be empty."), context: "Save queue")
            return false
        }
        if q.id == 0 { q.sortOrder = (queues.map(\.sortOrder).max() ?? 0) + 1 }
        let ok = await perform("Save queue") { try await services.queues.save(q) }
        // The engine caches queues; tell it, so a raised limit starts waiting downloads now (B24).
        _ = await perform("Apply queue") { try await services.downloads.queuesChanged() }
        await reloadQueues()
        return ok
    }

    func deleteQueue(_ queue: DownloadQueueInfo) async {
        guard !queue.isDefault else { return }
        await perform("Delete queue") { try await services.queues.delete(id: queue.id) }
        await reloadQueues()
    }

    /// Starts or stops a queue through the download engine.
    func setQueueRunning(_ queue: DownloadQueueInfo, running: Bool) async {
        await perform(running ? "Start queue" : "Stop queue") {
            if running {
                try await services.downloads.startQueue(queue.id)
            } else {
                try await services.downloads.stopQueue(queue.id)
            }
        }
        await reloadQueues()
    }

    // MARK: Schedules

    /// Saves a schedule and re-arms the scheduler.
    @discardableResult
    func saveSchedule(_ schedule: DownloadSchedule) async -> Bool {
        let ok = await perform("Save schedule") {
            try await services.schedules.save(schedule)
        }
        if ok { await services.scheduler.reload() }
        await reloadSchedules()
        return ok
    }

    func deleteSchedule(_ schedule: DownloadSchedule) async {
        if await perform("Delete schedule", { try await services.schedules.delete(id: schedule.id) }) {
            await services.scheduler.reload()
        }
        await reloadSchedules()
    }

    func setScheduleEnabled(_ schedule: DownloadSchedule, enabled: Bool) async {
        var s = schedule
        s.isEnabled = enabled
        await saveSchedule(s)
    }

    /// Confirms or cancels the pending post-completion action.
    func respondToScheduledAction(confirmed: Bool) async {
        guard let pending = pendingScheduledAction else { return }
        pendingScheduledAction = nil
        await services.scheduler.respondToPendingAction(id: pending.id, confirmed: confirmed)
    }
}

/// Pure helpers for editing categories.
enum CategoryEditing {
    /// Lowercases, strips dots/spaces and removes duplicates while keeping order.
    static func normalizedExtensions(_ raw: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for e in raw {
            let v = e.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ". \t"))
            guard !v.isEmpty, seen.insert(v).inserted else { continue }
            result.append(v)
        }
        return result
    }

    /// Parses a comma/space separated extension list.
    static func parseExtensions(_ text: String) -> [String] {
        normalizedExtensions(text.split(whereSeparator: { $0 == "," || $0 == " " || $0 == "\n" }).map(String.init))
    }
}
