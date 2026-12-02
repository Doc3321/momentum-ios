import MomentumKit
import SwiftUI
import WidgetKit

/// Tasks: triage everything that is not today.
struct TasksView: View {
    @Environment(AppModel.self) private var app
    @State private var view: TaskView = .inbox
    @State private var loaders: [TaskView: Loader<[TaskItem]>] = [:]
    @State private var editing: TaskItem?
    @State private var writeError: APIError?

    private let views: [(TaskView, String)] = [(.inbox, "Inbox"), (.upcoming, "Upcoming"), (.someday, "Someday"), (.open, "All")]

    var body: some View {
        NavigationStack {
            List {
                Picker("List", selection: $view) {
                    ForEach(views, id: \.0) { Text($0.1).tag($0.0) }
                }
                .pickerStyle(.segmented)
                .canvasRow()
                .padding(.vertical, Tokens.s2)

                if let writeError {
                    ErrorLine(error: writeError) { self.writeError = nil }.canvasRow()
                }

                if let loader = loaders[view] {
                    LoadView(state: loader.state, emptyMessage: emptyMessage, emptyActionTitle: "Capture",
                             emptyAction: { app.showCapture = true }, retry: { Task { await loader.load() } }) { tasks in
                        ForEach(grouped(tasks), id: \.title) { group in
                            Section {
                                ForEach(group.tasks) { task in
                                    row(task)
                                }
                            } header: {
                                SectionLabel(title: group.title, count: group.tasks.count)
                            }
                        }
                    }
                    .canvasRow()
                }
            }
            .listStyle(.plain)
            .canvas()
            .navigationTitle("Tasks")
            .refreshable { await loaders[view]?.load() }
            .sheet(item: $editing) { task in
                TaskEditor(task: task) { updated in
                    loaders[view]?.mutate { list in
                        if let i = list.firstIndex(where: { $0.id == updated.id }) { list[i] = updated }
                    }
                }
            }
        }
        .task(id: TaskKey(view: view, version: app.dataVersion)) {
            let loader = loaders[view] ?? app.loader { [view] in API.tasks(view) }
            loaders[view] = loader
            await loader.load()
        }
    }

    private struct TaskKey: Hashable {
        var view: TaskView
        var version: Int
    }

    private var emptyMessage: String {
        switch view {
        case .inbox: "Your inbox is empty. Capture anything that isn't scheduled yet."
        case .upcoming: "Nothing scheduled ahead."
        case .someday: "No someday tasks."
        default: "No open tasks. Capture what's next."
        }
    }

    private func grouped(_ tasks: [TaskItem]) -> [(title: String, tasks: [TaskItem])] {
        let top = tasks.filter { $0.parentId == nil && $0.status == .open }
        guard view == .upcoming || view == .open else { return [(title: view == .inbox ? "Inbox" : "Someday", tasks: top)] }
        let today = app.today
        var groups: [(title: String, tasks: [TaskItem])] = []
        let overdue = top.filter { $0.isOverdue(today: today) }
        if !overdue.isEmpty { groups.append((title: "Overdue", tasks: overdue)) }
        let dated = top.filter { ($0.dueDate.map { $0 >= today } ?? false) }
        let byDate = Dictionary(grouping: dated) { $0.dueDate! }
        for date in byDate.keys.sorted() {
            groups.append((title: DateText.relative(date, today: today), tasks: byDate[date] ?? []))
        }
        let undated = top.filter { $0.dueDate == nil }
        if !undated.isEmpty { groups.append((title: "No date", tasks: undated)) }
        return groups
    }

    @ViewBuilder
    private func row(_ task: TaskItem) -> some View {
        let today = app.today
        TaskRow(task: task, today: today) { Task { await complete(task) } }
            .onTapGesture { editing = task }
            .swipeActions(edge: .leading, allowsFullSwipe: true) {
                Button { Task { await complete(task) } } label: { Label("Complete", systemImage: "checkmark") }
                    .tint(Tokens.success)
            }
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                Button { Task { await schedule(task, today) } } label: { Label("Today", systemImage: "sun.max") }
                    .tint(Tokens.signal)
                Button { Task { await schedule(task, today.adding(days: 1)) } } label: { Label("Tomorrow", systemImage: "arrow.right") }
                    .tint(Tokens.info)
            }
            .accessibilityAction(named: "Edit") { editing = task }
            .listRowBackground(Color.clear)
    }

    private func complete(_ task: TaskItem) async {
        let current = view
        loaders[current]?.mutate { $0.removeAll { $0.id == task.id } }
        switch await app.send(API.completeTask(task.id)) {
        case .success:
            writeError = nil
            WidgetCenter.shared.reloadAllTimelines()
        case .failure(let error):
            if error != .unauthorized { writeError = error }
            await loaders[current]?.load()
        }
    }

    private func schedule(_ task: TaskItem, _ date: LocalDate) async {
        let current = view
        loaders[current]?.mutate { list in
            if current != .upcoming && current != .open { list.removeAll { $0.id == task.id } }
            else if let i = list.firstIndex(where: { $0.id == task.id }) { list[i].dueDate = date }
        }
        switch await app.send(API.scheduleTask(task.id, dueDate: date)) {
        case .success:
            writeError = nil
            WidgetCenter.shared.reloadAllTimelines()
        case .failure(let error):
            if error != .unauthorized { writeError = error }
            await loaders[current]?.load()
        }
    }
}

/// Edit a task's title, date, priority and notes.
struct TaskEditor: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let task: TaskItem
    let onSave: (TaskItem) -> Void

    @State private var title = ""
    @State private var notes = ""
    @State private var hasDate = false
    @State private var date = Date()
    @State private var priority = 0
    @State private var submit: SubmitState = .editing
    @State private var key = UUID().uuidString

    var body: some View {
        NavigationStack {
            Form {
                TextField("Title", text: $title, axis: .vertical)
                Section {
                    Toggle("Date", isOn: $hasDate)
                    if hasDate { DatePicker("Due", selection: $date, displayedComponents: .date) }
                    Picker("Priority", selection: $priority) {
                        Text("None").tag(0)
                        Text("Low").tag(1)
                        Text("Medium").tag(2)
                        Text("High").tag(3)
                    }
                }
                Section("Notes") {
                    TextField("Notes", text: $notes, axis: .vertical).lineLimit(3...8)
                }
                if case .failed(let error) = submit {
                    Text(error.userMessage).font(.mMeta).foregroundStyle(Tokens.destructive)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Tokens.background)
            .navigationTitle("Task")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { Task { await save() } }
                        .disabled(trimmedOrNil(title) == nil || submit == .submitting)
                }
            }
            .onAppear(perform: fill)
            .onChange(of: [title, notes]) { _, _ in edited() }
            .onChange(of: hasDate) { _, _ in edited() }
            .onChange(of: date) { _, _ in edited() }
            .onChange(of: priority) { _, _ in edited() }
        }
    }

    private func fill() {
        title = task.title
        notes = task.notes ?? ""
        priority = task.priority
        if let due = task.dueDate {
            hasDate = true
            date = due.start(in: app.timeZone)
        }
    }

    /// Editing after a failure means a different body: a new idempotency key.
    private func edited() {
        if case .failed = submit {
            submit = SubmitMachine.transition(submit, .edit).applied(to: submit)
            key = UUID().uuidString
        }
    }

    private func save() async {
        guard let title = trimmedOrNil(title) else { return }
        guard case .move(let next) = SubmitMachine.transition(submit, .submit) else { return }
        submit = next
        let due = hasDate ? LocalDate(date, in: app.timeZone) : nil
        switch await app.send(API.updateTask(task.id, title: title, notes: notes, dueDate: due, priority: priority), key: key) {
        case .success(let updated):
            submit = SubmitMachine.transition(submit, .succeeded).applied(to: submit)
            onSave(updated)
            WidgetCenter.shared.reloadAllTimelines()
            dismiss()
        case .failure(let error):
            submit = SubmitMachine.transition(submit, .failed(error)).applied(to: submit)
        }
    }
}
