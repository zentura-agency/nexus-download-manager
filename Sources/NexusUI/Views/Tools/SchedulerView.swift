import SwiftUI
import NexusCore

/// Queues, queue contents (drag to reorder) and schedules.
struct SchedulerView: View {
    /// Queue summary; notes when the global Settings value caps this queue (U2).
    nonisolated static func queueLine(active: Int, waiting: Int, queueLimit: Int, globalLimit: Int, running: Bool) -> String {
        let cap = queueLimit > globalLimit ? " (Settings allows \(globalLimit) in total)" : ""
        return "\(active) downloading · \(waiting) waiting · \(queueLimit) at a time\(cap) · \(running ? "Running" : "Stopped")"
    }

    let model: AppModel
    @ViewState private var vm: SchedulerViewModel

    init(model: AppModel) {
        self.model = model
        _vm = ViewState(initialValue: SchedulerViewModel(model: model))
    }

    var body: some View {
        Group {
            if model.loadState != .loaded {
                LoadingStateView(message: "Loading queues…")
            } else {
                HSplitView {
                    QueueListColumn(model: model, vm: vm)
                        .frame(minWidth: 260, idealWidth: 300, maxWidth: 380)
                    VSplitView {
                        QueueContentsColumn(model: model, vm: vm)
                            .frame(minHeight: 200)
                        ScheduleListSection(model: model, vm: vm)
                            .frame(minHeight: 200)
                    }
                }
            }
        }
        .navigationTitle("Scheduler")
        .toolbar {
            ToolbarItemGroup {
                Button { model.coordinator.present(.queueEditor(nil)) } label: {
                    Label("New Queue", systemImage: "plus.rectangle.on.rectangle")
                }
                .help("Create a queue")
                Button { model.coordinator.present(.scheduleEditor(nil)) } label: {
                    Label("New Schedule", systemImage: "calendar.badge.plus")
                }
                .help("Create a schedule")
            }
        }
    }
}

struct QueueListColumn: View {
    let model: AppModel
    @Bindable var vm: SchedulerViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHeader("Queues", subtitle: "Start or stop a queue and set how many downloads run at once")
                .padding(Spacing.m)
            if vm.queues.isEmpty {
                EmptyStateView("No Queues", systemImage: "list.number", message: "Queues appear after the database loads.")
            } else {
                List(selection: Binding(get: { vm.effectiveQueueID }, set: { vm.selectedQueueID = $0 })) {
                    ForEach(vm.queues) { queue in
                        QueueRow(model: model, queue: queue, active: vm.downloads(in: queue.id).filter(\.item.status.isActive).count,
                                 waiting: vm.downloads(in: queue.id).filter { $0.item.status == .queued }.count)
                            .tag(Optional(queue.id))
                    }
                }
                .listStyle(.inset)
                // K2: Delete removes the selected queue (asks first); Return renames it.
                .onDeleteCommand {
                    if let q = vm.selectedQueue, !q.isDefault { vm.pendingQueueDeletion = q }
                }
                .onKeyPress(.return) {
                    guard let q = vm.selectedQueue else { return .ignored }
                    model.coordinator.present(.queueEditor(q))
                    return .handled
                }
                .confirmationDialog("Delete the queue “\(vm.pendingQueueDeletion?.name ?? "")”?",
                                    isPresented: Binding(get: { vm.pendingQueueDeletion != nil },
                                                         set: { if !$0 { vm.pendingQueueDeletion = nil } }),
                                    presenting: vm.pendingQueueDeletion) { q in
                    Button("Delete Queue", role: .destructive) { Task { await model.deleteQueue(q) } }
                    Button("Cancel", role: .cancel) {}
                } message: { _ in
                    Text("Its downloads move to the default queue. Files are not deleted.")
                }
            }
        }
    }
}

struct QueueRow: View {
    let model: AppModel
    let queue: DownloadQueueInfo
    let active: Int
    let waiting: Int

    var body: some View {
        HStack(spacing: Spacing.s) {
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                HStack(spacing: Spacing.xs) {
                    Text(queue.name).font(Typography.body.weight(.medium))
                    if queue.isDefault {
                        Text("Default").font(Typography.caption).foregroundStyle(Palette.secondaryLabel)
                    }
                }
                Text(verbatim: SchedulerView.queueLine(active: active, waiting: waiting, queueLimit: queue.maxConcurrent, globalLimit: model.settings.downloads.maxConcurrentDownloads, running: queue.isRunning))
                    .font(Typography.caption)
                    .foregroundStyle(queue.isRunning ? StatusTone.success.color : Palette.secondaryLabel)
            }
            Spacer()
            Stepper("Simultaneous", value: Binding(
                get: { queue.maxConcurrent },
                set: { value in
                    var q = queue
                    q.maxConcurrent = value
                    Task { await model.saveQueue(q) }
                }), in: 1...32)
                .labelsHidden()
                .accessibilityLabel("Simultaneous downloads for \(queue.name)")
                .accessibilityValue("\(queue.maxConcurrent)")
            Button {
                Task { await model.setQueueRunning(queue, running: !queue.isRunning) }
            } label: {
                Image(systemName: queue.isRunning ? "stop.fill" : "play.fill")
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(queue.isRunning ? "Stop \(queue.name)" : "Start \(queue.name)")
            .help(queue.isRunning ? "Stop starting downloads from this queue" : "Start this queue")
        }
        .contextMenu {
            Button("Rename…") { model.coordinator.present(.queueEditor(queue)) }
            Button("Delete Queue", role: .destructive) { Task { await model.deleteQueue(queue) } }
                .disabled(queue.isDefault)
            if queue.isDefault {
                Text("The default queue can't be deleted.")
            }
        }
    }
}

struct QueueContentsColumn: View {
    let model: AppModel
    let vm: SchedulerViewModel

    var body: some View {
        let rows = vm.downloads(in: vm.effectiveQueueID)
        VStack(alignment: .leading, spacing: 0) {
            SectionHeader(vm.selectedQueue.map { "Downloads in \($0.name)" } ?? "Downloads",
                          subtitle: "Drag to change the order in which downloads start")
                .padding(Spacing.m)
            if rows.isEmpty {
                EmptyStateView("Queue Is Empty", systemImage: "tray",
                               message: "Unfinished downloads assigned to this queue appear here.")
            } else {
                List {
                    ForEach(rows) { row in
                        QueuedDownloadRow(model: model, row: row)
                    }
                    .onMove { source, destination in
                        Task { await vm.move(from: source, to: destination) }
                    }
                }
                .listStyle(.inset)
            }
        }
    }
}

struct QueuedDownloadRow: View {
    let model: AppModel
    let row: DownloadRow

    var body: some View {
        HStack(spacing: Spacing.m) {
            Image(systemName: "line.3.horizontal")
                .foregroundStyle(Palette.tertiaryLabel)
                .accessibilityHidden(true)
            Text(row.item.fileName).lineLimit(1).truncationMode(.middle)
            Spacer()
            StatusBadge(row.status)
            Picker("Priority", selection: Binding(
                get: { row.item.priority },
                set: { p in Task { await model.setDownloadPriority([row.id], p) } })) {
                ForEach(DownloadPriority.allCases, id: \.self) { Text($0.displayName).tag($0) }
            }
            .labelsHidden()
            .frame(width: 100)
            .accessibilityLabel("Priority for \(row.item.fileName)")
        }
    }
}

struct ScheduleListSection: View {
    let model: AppModel
    let vm: SchedulerViewModel

    var body: some View {
        let schedules = vm.schedules
        VStack(alignment: .leading, spacing: 0) {
            SectionHeader("Schedules", subtitle: "Start and stop queues automatically") {
                Button("New Schedule…") { model.coordinator.present(.scheduleEditor(nil)) }
                    .controlSize(.small)
            }
            .padding(Spacing.m)
            if schedules.isEmpty {
                EmptyStateView("No Schedules", systemImage: "calendar.badge.clock",
                               message: "Create a schedule to download at night or limit bandwidth during the day.",
                               actionTitle: "New Schedule…") { model.coordinator.present(.scheduleEditor(nil)) }
            } else {
                List(schedules, selection: Binding(get: { vm.selectedScheduleID }, set: { vm.selectedScheduleID = $0 })) { schedule in
                    HStack(spacing: Spacing.m) {
                        Toggle(schedule.name, isOn: Binding(
                            get: { schedule.isEnabled },
                            set: { enabled in Task { await model.setScheduleEnabled(schedule, enabled: enabled) } }))
                            .labelsHidden()
                            .accessibilityLabel("Enable \(schedule.name)")
                        VStack(alignment: .leading, spacing: Spacing.xxs) {
                            Text(schedule.name).font(Typography.body.weight(.medium))
                            Text(SchedulerViewModel.summary(of: schedule, queueName: model.queueName(schedule.queueID)))
                                .font(Typography.caption)
                                .foregroundStyle(Palette.secondaryLabel)
                        }
                        Spacer()
                        Button("Edit…") { model.coordinator.present(.scheduleEditor(schedule)) }
                            .controlSize(.small)
                        Button {
                            vm.pendingScheduleDeletion = schedule
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Delete \(schedule.name)")
                    }
                }
                .listStyle(.inset)
                // K3: Delete removes the selected schedule; both paths ask first.
                .onDeleteCommand {
                    if let id = vm.selectedScheduleID, let s = schedules.first(where: { $0.id == id }) { vm.pendingScheduleDeletion = s }
                }
                .confirmationDialog("Delete the schedule “\(vm.pendingScheduleDeletion?.name ?? "")”?",
                                    isPresented: Binding(get: { vm.pendingScheduleDeletion != nil },
                                                         set: { if !$0 { vm.pendingScheduleDeletion = nil } }),
                                    presenting: vm.pendingScheduleDeletion) { s in
                    Button("Delete Schedule", role: .destructive) { Task { await model.deleteSchedule(s) } }
                    Button("Cancel", role: .cancel) {}
                }
            }
        }
    }
}
