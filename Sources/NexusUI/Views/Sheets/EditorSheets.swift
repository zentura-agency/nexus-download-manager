import SwiftUI
import NexusCore

/// Create or edit a category.
struct CategoryEditorSheet: View {
    let model: AppModel
    @ViewState private var draft: CategoryDraft
    @Environment(\.dismiss) private var systemDismiss
    @Environment(\.promptClose) private var promptClose
    private func dismiss() { if let promptClose { promptClose() } else { systemDismiss() } }

    init(model: AppModel, category: DownloadCategory?) {
        self.model = model
        let next = (model.categories.map(\.sortOrder).max() ?? 0) + 1
        _draft = ViewState(initialValue: CategoryDraft(category: category, nextSortOrder: next))
    }

    var body: some View {
        SheetScaffold(title: draft.id == 0 ? "New Category" : "Edit Category", width: 480) {
            Form {
                TextField("Name", text: $draft.name)
                    .disabled(draft.isBuiltIn)
                    .help(draft.isBuiltIn ? "Built-in categories keep their names" : "")
                Picker("Symbol", selection: $draft.symbolName) {
                    ForEach(Self.symbols(including: draft.symbolName), id: \.self) { symbol in
                        Label(symbol, systemImage: symbol).tag(symbol)
                    }
                }
                TextField("Extensions", text: $draft.extensionsText, prompt: Text("e.g. psd, ai, sketch"))
                if !draft.extensions.isEmpty {
                    Text(draft.extensions.map { ".\($0)" }.joined(separator: " "))
                        .font(Typography.monoCaption)
                        .foregroundStyle(Palette.dialogSecondaryText)
                }
                HStack {
                    LabeledContent("Folder") {
                        Text(draft.directory ?? "Default folder / \(draft.name.isEmpty ? "Name" : draft.name)")
                            .lineLimit(1).truncationMode(.middle)
                            .foregroundStyle(Palette.dialogSecondaryText)
                    }
                    Button("Choose…") {
                        Task {
                            if let url = await SystemActions.chooseDirectory(title: "Category Folder", startingAt: draft.directory) {
                                draft.directory = url.path
                            }
                        }
                    }
                    if draft.directory != nil {
                        Button("Reset") { draft.directory = nil }
                    }
                }
                ProblemList(problems: draft.problems)
            }
            .formStyle(.grouped)
            .frame(height: 300)
        } footer: {
            Spacer()
            Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
            Button("Save") {
                Task { if await model.saveCategory(draft.makeCategory()) { dismiss() } }
            }
            .keyboardShortcut(.defaultAction)
            .disabled(!draft.problems.isEmpty)
        }
    }

    static func symbols(including current: String) -> [String] {
        CategoryDraft.suggestedSymbols.contains(current) ? CategoryDraft.suggestedSymbols : [current] + CategoryDraft.suggestedSymbols
    }
}

/// Create or rename a queue.
struct QueueEditorSheet: View {
    let model: AppModel
    @ViewState private var queue: DownloadQueueInfo
    @Environment(\.dismiss) private var systemDismiss
    @Environment(\.promptClose) private var promptClose
    private func dismiss() { if let promptClose { promptClose() } else { systemDismiss() } }

    init(model: AppModel, queue: DownloadQueueInfo?) {
        self.model = model
        _queue = ViewState(initialValue: queue ?? DownloadQueueInfo(id: 0, name: "New Queue", maxConcurrent: 2, isDefault: false))
    }

    var body: some View {
        let nameEmpty = queue.name.trimmingCharacters(in: .whitespaces).isEmpty
        SheetScaffold(title: queue.id == 0 ? "New Queue" : "Edit Queue", width: 420) {
            Form {
                TextField("Name", text: $queue.name)
                Stepper(value: $queue.maxConcurrent, in: 1...32) {
                    LabeledContent("Simultaneous downloads", value: "\(queue.maxConcurrent)")
                }
            }
            .formStyle(.grouped)
            .frame(height: 120)
        } footer: {
            Spacer()
            Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
            Button("Save") { Task { if await model.saveQueue(queue) { dismiss() } } }
                .keyboardShortcut(.defaultAction)
                .disabled(nameEmpty)
        }
    }
}

/// Create or edit a schedule.
struct ScheduleEditorSheet: View {
    let model: AppModel
    @ViewState private var draft: ScheduleDraft
    @Environment(\.dismiss) private var systemDismiss
    @Environment(\.promptClose) private var promptClose
    private func dismiss() { if let promptClose { promptClose() } else { systemDismiss() } }

    init(model: AppModel, schedule: DownloadSchedule?) {
        self.model = model
        _draft = ViewState(initialValue: ScheduleDraft(schedule: schedule))
    }

    var body: some View {
        SheetScaffold(title: draft.id == 0 ? "New Schedule" : "Edit Schedule", width: 520) {
            Form {
                Section {
                    TextField("Name", text: $draft.name)
                    Picker("Queue", selection: $draft.queueID) {
                        Text("Default (\(model.queueName(nil)))").tag(Int64?.none)
                        ForEach(model.queues.filter { !$0.isDefault }) { Text($0.name).tag(Int64?.some($0.id)) }
                    }
                    Toggle("Enabled", isOn: $draft.isEnabled)
                }
                Section("Time") {
                    DatePicker("Start", selection: $draft.start, displayedComponents: .hourAndMinute)
                    Toggle("Stop at a set time", isOn: $draft.hasStop)
                    if draft.hasStop {
                        DatePicker("Stop", selection: $draft.stop, displayedComponents: .hourAndMinute)
                    }
                    Picker("Repeat", selection: $draft.repeats) {
                        Text("On selected weekdays").tag(true)
                        Text("Once").tag(false)
                    }
                    if draft.repeats {
                        WeekdayToggles(selection: $draft.weekdays)
                    } else {
                        DatePicker("Date", selection: $draft.oneShotDate, displayedComponents: .date)
                    }
                }
                Section("While Active") {
                    Toggle("Limit download speed", isOn: $draft.hasBandwidthLimit)
                    if draft.hasBandwidthLimit {
                        TextField("Limit per second", text: $draft.bandwidthLimitText, prompt: Text("e.g. 1 MB"))
                    }
                }
                Section("When the Queue Finishes") {
                    Picker("Then", selection: $draft.action) {
                        ForEach(PostCompletionAction.allCases, id: \.self) { Text($0.displayName).tag($0) }
                    }
                    if draft.action == .sleep || draft.action == .shutdown {
                        Label("Nexus asks for confirmation with a countdown before putting your Mac to sleep or shutting it down. macOS also asks you to allow Nexus to control System Events (Automation permission).",
                              systemImage: "exclamationmark.triangle")
                            .font(Typography.caption)
                            .foregroundStyle(StatusTone.warning.color)
                    }
                }
                ProblemList(problems: draft.problems)
            }
            .formStyle(.grouped)
            .frame(height: 460)
        } footer: {
            Spacer()
            Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
            Button("Save") {
                Task {
                    do {
                        if await model.saveSchedule(try draft.makeSchedule()) { dismiss() }
                    } catch {
                        model.coordinator.report(error, context: "Save schedule")
                    }
                }
            }
            .keyboardShortcut(.defaultAction)
            .disabled(!draft.problems.isEmpty)
        }
    }
}

/// Seven weekday toggle buttons (locale-ordered).
struct WeekdayToggles: View {
    @Binding var selection: Set<Int>

    var body: some View {
        let calendar = Calendar.current
        let symbols = calendar.veryShortWeekdaySymbols
        let names = calendar.weekdaySymbols
        let order = (0..<7).map { (calendar.firstWeekday - 1 + $0) % 7 + 1 }
        HStack(spacing: Spacing.xs) {
            ForEach(order, id: \.self) { day in
                let on = selection.contains(day)
                Button(symbols[day - 1]) {
                    if on { selection.remove(day) } else { selection.insert(day) }
                }
                .buttonStyle(.bordered)
                .tint(on ? Palette.accent : nil)
                .accessibilityLabel(names[day - 1])
                .accessibilityValue(on ? "On" : "Off")
            }
        }
    }
}
