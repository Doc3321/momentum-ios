import MomentumKit
import SwiftUI
import WidgetKit

/// Habits: log and shape. Consistency is shown as plain facts, never as pressure.
struct HabitsView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var loader: Loader<[Habit]>?
    @State private var writeError: APIError?
    @State private var adding = false

    var body: some View {
        NavigationStack {
            List {
                ScreenTitle(lead: "Habits.", rest: headline).canvasRow()
                if let writeError {
                    ErrorLine(error: writeError) { self.writeError = nil }.canvasRow()
                }
                if let loader {
                    LoadView(state: loader.state, emptyMessage: "No habits yet. Start with one small daily habit.",
                             emptyActionTitle: "New habit", emptyAction: { adding = true },
                             retry: { Task { await loader.load() } }) { habits in
                        let today = habits.filter { $0.today.scheduled && $0.archivedAt == nil }
                        let rest = habits.filter { !$0.today.scheduled && $0.archivedAt == nil }
                        if !today.isEmpty {
                            Section { ForEach(today) { row($0) } } header: { SectionLabel(title: "Today", count: today.count) }
                        }
                        if !rest.isEmpty {
                            Section { ForEach(rest) { row($0) } } header: { SectionLabel(title: "Not scheduled today", count: rest.count) }
                        }
                    }
                    .canvasRow()
                }
            }
            .listStyle(.plain)
            .canvas()
            .navigationTitle("Habits")
            .toolbar(removing: .title)
            .toolbarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { adding = true } label: { Image(systemName: "plus") }
                        .accessibilityLabel("New habit")
                }
            }
            .refreshable { await loader?.load() }
            .sheet(isPresented: $adding) {
                NewHabitSheet { habit in loader?.mutate { $0.append(habit) } }
                    .presentationDetents([.medium])
            }
        }
        .task(id: app.dataVersion) {
            if loader == nil { loader = app.loader { API.habits() } }
            await loader?.load()
        }
    }

    private var headline: String? {
        guard let habits = loader?.value else { return nil }
        let progress = HabitSummary.progress(habits)
        return progress.due == 0 ? nil : "\(progress.done) of \(progress.due) today."
    }

    @ViewBuilder
    private func row(_ habit: Habit) -> some View {
        HStack(spacing: Tokens.s3) {
            Button { Task { await set(habit, count: habit.countAfterTap) } } label: {
                HabitRing(habit: habit).frame(width: Tokens.target, height: Tokens.target)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(habit.kind == .build ? "Log \(habit.name)" : "Record one \(habit.name)")

            VStack(alignment: .leading, spacing: 2) {
                Text(habit.name).font(.mBody).foregroundStyle(Tokens.foreground)
                Text(meta(habit)).font(.mMeta).monospacedDigit().foregroundStyle(Tokens.muted)
            }
            Spacer()
        }
        .frame(minHeight: 56)
        .contextMenu {
            if habit.today.count > 0 || habit.today.skipped {
                Button("Clear today", systemImage: "arrow.uturn.backward") { Task { await set(habit, count: 0) } }
            }
            if !habit.today.skipped {
                Button("Skip today", systemImage: "forward") { Task { await set(habit, count: 0, skipped: true) } }
            }
        }
        .swipeActions(edge: .trailing) {
            Button { Task { await set(habit, count: 0, skipped: true) } } label: { Label("Skip", systemImage: "forward") }
                .tint(Tokens.faint)
        }
        .listRowBackground(Color.clear)
    }

    /// Facts only: today's count and the rolling 7-day consistency, plus "never miss twice" recovery.
    private func meta(_ habit: Habit) -> String {
        var parts: [String] = []
        if habit.today.skipped {
            parts.append("Skipped today")
        } else if habit.targetCount > 1 {
            parts.append("\(habit.today.count) of \(habit.targetCount)\(habit.unit.map { " \($0)" } ?? "")")
        } else if habit.kind == .reduce {
            parts.append(habit.today.count == 0 ? "None today" : "\(habit.today.count) today")
        }
        if let c = habit.stats.consistency7 {
            parts.append("\(Int((c * 7).rounded())) of last 7 days")
        }
        if let r = habit.stats.recoveryRate, r > 0 {
            parts.append("back on track \(Int((r * 100).rounded()))% after a miss")
        }
        return parts.isEmpty ? (habit.kind == .build ? "Build" : "Reduce") : parts.joined(separator: " · ")
    }

    private func set(_ habit: Habit, count: Int, skipped: Bool = false) async {
        loader?.mutate { list in
            if let i = list.firstIndex(where: { $0.id == habit.id }) {
                list[i].today.count = count
                list[i].today.skipped = skipped
            }
        }
        let endpoint = count == 0 && !skipped
            ? API.clearHabitLog(habit.id, date: app.today)
            : API.logHabit(habit.id, date: app.today, count: count, skipped: skipped)
        switch await app.send(endpoint) {
        case .success(let updated):
            loader?.mutate { list in
                if let i = list.firstIndex(where: { $0.id == habit.id }) { list[i] = updated }
            }
            writeError = nil
            WidgetCenter.shared.reloadAllTimelines()
        case .failure(let error):
            loader?.mutate { list in
                if let i = list.firstIndex(where: { $0.id == habit.id }) { list[i] = habit }
            }
            if error != .unauthorized { writeError = error }
        }
    }
}

struct NewHabitSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let onCreate: (Habit) -> Void
    @State private var name = ""
    @State private var kind: HabitKind = .build
    @State private var submit: SubmitState = .editing
    @State private var id = UUID()

    var body: some View {
        NavigationStack {
            Form {
                TextField("Name", text: $name)
                Picker("Kind", selection: $kind) {
                    Text("Build").tag(HabitKind.build)
                    Text("Reduce").tag(HabitKind.reduce)
                }
                .pickerStyle(.segmented)
                if case .failed(let error) = submit {
                    Text(error.userMessage).font(.mMeta).foregroundStyle(Tokens.destructive)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Tokens.background)
            .navigationTitle("New habit")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") { Task { await save() } }
                        .disabled(trimmedOrNil(name) == nil || submit == .submitting)
                }
            }
        }
    }

    private func save() async {
        guard let name = trimmedOrNil(name), case .move(let next) = SubmitMachine.transition(submit, .submit) else { return }
        submit = next
        // The client-generated id makes a retried create a no-op on the server.
        switch await app.send(API.createHabit(id: id, name: name, kind: kind)) {
        case .success(let habit):
            submit = SubmitMachine.transition(submit, .succeeded).applied(to: submit)
            onCreate(habit)
            dismiss()
        case .failure(let error):
            submit = SubmitMachine.transition(submit, .failed(error)).applied(to: submit)
        }
    }
}
