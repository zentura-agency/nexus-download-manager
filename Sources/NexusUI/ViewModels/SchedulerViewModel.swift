import Foundation
import Observation
import NexusCore

/// Scheduler screen: queues, the downloads of the selected queue (reorderable) and schedules.
@MainActor @Observable
final class SchedulerViewModel {
    let model: AppModel
    var selectedQueueID: Int64?
    /// K2: keyboard deletion asks first.
    var pendingQueueDeletion: DownloadQueueInfo?
    var selectedScheduleID: DownloadSchedule.ID?
    var pendingScheduleDeletion: DownloadSchedule?

    init(model: AppModel) {
        self.model = model
    }

    var queues: [DownloadQueueInfo] { model.queues }
    var schedules: [DownloadSchedule] { model.schedules.sorted { $0.startMinute < $1.startMinute } }

    var effectiveQueueID: Int64? { selectedQueueID ?? model.defaultQueueID ?? queues.first?.id }
    var selectedQueue: DownloadQueueInfo? { queues.first { $0.id == effectiveQueueID } }

    /// Unfinished downloads in `queueID` ordered by queue position.
    func downloads(in queueID: Int64?) -> [DownloadRow] {
        guard let queueID else { return [] }
        let fallback = model.defaultQueueID
        return model.downloads.rows
            .filter { ($0.item.queueID ?? fallback) == queueID && !$0.item.status.isFinished }
            .sorted { ($0.item.queuePosition, $0.item.createdAt) < ($1.item.queuePosition, $1.item.createdAt) }
    }

    /// Reorders by drag and drop and persists through `DownloadEngine.reorder`.
    func move(from source: IndexSet, to destination: Int) async {
        guard let queueID = effectiveQueueID else { return }
        let ids = downloads(in: queueID).map(\.id)
        await model.reorderQueue(queueID, orderedIDs: Self.reordered(ids, from: source, to: destination))
    }

    nonisolated static func reordered(_ ids: [UUID], from source: IndexSet, to destination: Int) -> [UUID] {
        var result = ids
        let moving = source.sorted().compactMap { $0 < ids.count ? ids[$0] : nil }
        let insertion = destination - source.filter { $0 < destination }.count
        for index in source.sorted(by: >) where index < result.count { result.remove(at: index) }
        result.insert(contentsOf: moving, at: max(0, min(result.count, insertion)))
        return result
    }

    /// One-line human description of a schedule.
    nonisolated static func summary(of schedule: DownloadSchedule, queueName: String,
                                    calendar: Calendar = .current) -> String {
        var parts: [String] = []
        let start = ScheduleTime.label(minutes: schedule.startMinute)
        let window = schedule.stopMinute.map { "\(start)–\(ScheduleTime.label(minutes: $0))" } ?? "at \(start)"
        if schedule.weekdayMask == 0 {
            if let date = schedule.oneShotDate {
                parts.append("Once on \(date.formatted(date: .abbreviated, time: .omitted)) \(window)")
            } else {
                parts.append("Once \(window)")
            }
        } else if schedule.weekdayMask & 0b111_1111 == 0b111_1111 {
            parts.append("Every day \(window)")
        } else {
            let symbols = calendar.shortWeekdaySymbols
            let days = (1...7).filter { schedule.runsOn(weekday: $0) }.map { symbols[$0 - 1] }
            parts.append("\(days.joined(separator: ", ")) \(window)")
        }
        parts.append(queueName)
        if let limit = schedule.bandwidthLimit { parts.append("limit \(Formatting.speed(Double(limit)))") }
        if schedule.postCompletionAction != .none { parts.append("then \(schedule.postCompletionAction.displayName)") }
        return parts.joined(separator: " · ")
    }
}

/// Minute-of-day conversions for schedules.
enum ScheduleTime {
    static func minutes(from date: Date, calendar: Calendar = .current) -> Int {
        let c = calendar.dateComponents([.hour, .minute], from: date)
        return min(1439, max(0, (c.hour ?? 0) * 60 + (c.minute ?? 0)))
    }

    static func date(minutes: Int, on day: Date = Date(), calendar: Calendar = .current) -> Date {
        let start = calendar.startOfDay(for: day)
        return calendar.date(byAdding: .minute, value: min(1439, max(0, minutes)), to: start) ?? start
    }

    static func label(minutes: Int) -> String {
        String(format: "%02d:%02d", minutes / 60, minutes % 60)
    }
}

/// Editable form state for a schedule.
struct ScheduleDraft: Equatable {
    var id: Int64 = 0
    var name = "New Schedule"
    var queueID: Int64?
    var isEnabled = true
    var start: Date
    var hasStop = false
    var stop: Date
    var repeats = true
    /// Calendar weekdays (1 = Sunday … 7 = Saturday).
    var weekdays: Set<Int> = Set(1...7)
    var oneShotDate = Date()
    var action: PostCompletionAction = .none
    var hasBandwidthLimit = false
    var bandwidthLimitText = ""
    var lastRunAt: Date?

    init(schedule: DownloadSchedule? = nil, calendar: Calendar = .current) {
        start = ScheduleTime.date(minutes: schedule?.startMinute ?? 120, calendar: calendar)
        stop = ScheduleTime.date(minutes: schedule?.stopMinute ?? 420, calendar: calendar)
        guard let s = schedule else { return }
        id = s.id
        name = s.name
        queueID = s.queueID
        isEnabled = s.isEnabled
        hasStop = s.stopMinute != nil
        repeats = s.weekdayMask != 0
        weekdays = Set((1...7).filter { s.runsOn(weekday: $0) })
        if weekdays.isEmpty { weekdays = Set(1...7) }
        oneShotDate = s.oneShotDate ?? Date()
        action = s.postCompletionAction
        hasBandwidthLimit = s.bandwidthLimit != nil
        bandwidthLimitText = s.bandwidthLimit.map { EditableByteCount.text(for: $0) } ?? ""
        lastRunAt = s.lastRunAt
    }

    /// Validation problems (empty when the draft can be saved).
    var problems: [String] {
        var p: [String] = []
        if name.trimmingCharacters(in: .whitespaces).isEmpty { p.append("Enter a name.") }
        if repeats && weekdays.isEmpty { p.append("Choose at least one weekday.") }
        if hasBandwidthLimit, Formatting.parseByteCount(bandwidthLimitText).map({ $0 <= 0 }) ?? true {
            p.append("Enter a bandwidth limit such as “1 MB”.")
        }
        return p
    }

    static func mask(for weekdays: Set<Int>) -> Int {
        weekdays.filter { (1...7).contains($0) }.reduce(0) { $0 | (1 << ($1 - 1)) }
    }

    func makeSchedule(calendar: Calendar = .current) throws -> DownloadSchedule {
        if let problem = problems.first { throw NexusError.invalidArgument(problem) }
        return DownloadSchedule(
            id: id, name: name.trimmingCharacters(in: .whitespaces), queueID: queueID, isEnabled: isEnabled,
            startMinute: ScheduleTime.minutes(from: start, calendar: calendar),
            stopMinute: hasStop ? ScheduleTime.minutes(from: stop, calendar: calendar) : nil,
            weekdayMask: repeats ? Self.mask(for: weekdays) : 0,
            oneShotDate: repeats ? nil : calendar.startOfDay(for: oneShotDate),
            postCompletionAction: action,
            bandwidthLimit: hasBandwidthLimit ? Formatting.parseByteCount(bandwidthLimitText) : nil,
            lastRunAt: lastRunAt)
    }
}
