import MomentumKit
import SwiftUI
import WidgetKit

struct EveningData: LoadableContent {
    var plan: Plan
    var openTasks: [TaskItem]
    var isEmptyContent: Bool { false }
}

/// Evening review (Seneca, *On Anger* 3.36; Epictetus, *Discourses* 3.10):
/// the morning's intention quoted, each obstacle's outcome, three questions,
/// effort (not outcome), a decision for every open task, then shut down.
struct EveningView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var loader: Loader<EveningData>?
    @State private var draft: EveningDraft?
    @State private var step: EveningStep = .questions
    @State private var saveError: APIError?
    /// One key per write, kept across retries of "Finish" so nothing applies twice.
    @State private var keys: [String: String] = [:]

    var body: some View {
        Group {
            if let loader {
                switch loader.state {
                case .loaded(let data), .loading(previous: let data?), .failed(_, previous: let data?):
                    flow(data)
                case .failed(let error, previous: nil):
                    Form { ErrorLine(error: error) { Task { await loader.load() } } }
                case .idle, .loading(previous: nil), .empty:
                    ProgressView()
                }
            } else {
                ProgressView()
            }
        }
        .scrollContentBackground(.hidden)
        .background(Tokens.background)
        .navigationTitle("Evening")
        .task {
            if loader == nil { loader = makeLoader() }
            await loader?.load()
            if draft == nil, let data = loader?.value {
                draft = EveningDraft(plan: data.plan)
                step = data.plan.isReviewed ? .finished : EveningMachine.first(context(data))
            }
        }
    }

    private func context(_ data: EveningData) -> EveningContext {
        EveningContext(
            hasObstacles: data.plan.supportsPractice && !data.plan.premeditation.isEmpty,
            allTasksDecided: draft?.allDecided(data.openTasks) ?? data.openTasks.isEmpty
        )
    }

    private func go(_ event: EveningEvent, _ data: EveningData) {
        switch EveningMachine.transition(step, event, context(data)) {
        case .move(let next): withAnimation(Tokens.quick) { step = next }
        case .stay: break
        case .refuse: log.warning("evening transition refused: from=\(step.rawValue, privacy: .public) event=\(event.rawValue, privacy: .public)")
        }
    }

    @ViewBuilder
    private func flow(_ data: EveningData) -> some View {
        Form {
            if let intention = data.plan.intention {
                Section {
                    Text("“\(intention)”").font(.mBody).italic().foregroundStyle(Tokens.foreground)
                } header: { Text("This morning") }
            }
            if let binding = Binding($draft) {
                switch step {
                case .obstacles: obstacles(data, binding)
                case .questions: questions(data.plan, binding)
                case .effort: effort(binding)
                case .decideTasks, .finishing: tasks(data, binding)
                case .finished: finished(data.plan)
                }
            }
            if let saveError {
                ErrorLine(error: saveError) { Task { await finish(data) } }
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .bottomBar) {
                if step != .finished {
                    if case .move = EveningMachine.transition(step, .back, context(data)) {
                        Button("Back") { go(.back, data) }
                    }
                    Spacer()
                    if step == .decideTasks || step == .finishing {
                        Button(step == .finishing ? "Finishing" : "Finish the day") { Task { await finish(data) } }
                            .buttonStyle(.glassProminent)
                            .disabled(!context(data).allTasksDecided || step == .finishing)
                    } else {
                        Button("Next") { go(.next, data) }.buttonStyle(.glassProminent)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func obstacles(_ data: EveningData, _ draft: Binding<EveningDraft>) -> some View {
        ForEach(data.plan.premeditation) { line in
            Section {
                Picker("Outcome", selection: Binding(
                    get: { draft.wrappedValue.outcomes[line.id] },
                    set: { draft.wrappedValue.outcomes[line.id] = $0 }
                )) {
                    Text("Not set").tag(ObstacleOutcome?.none)
                    ForEach(ObstacleOutcome.allCases, id: \.self) { Text($0.label).tag(ObstacleOutcome?.some($0)) }
                }
                .pickerStyle(.segmented)
            } header: {
                Text("If \(line.obstacle)")
            } footer: {
                if let response = line.response { Text("You planned: \(response)") }
            }
        }
    }

    @ViewBuilder
    private func questions(_ plan: Plan, _ draft: Binding<EveningDraft>) -> some View {
        if plan.supportsPractice {
            Section("What did I do well today?") {
                TextField("", text: draft.well, axis: .vertical).lineLimit(2...6)
            }
            Section("Where did I fall short?") {
                TextField("", text: draft.short, axis: .vertical).lineLimit(2...6)
            }
            Section {
                TextField("", text: draft.next, axis: .vertical).lineLimit(2...6)
            } header: {
                Text("What will I do differently?")
            } footer: {
                Text("Seneca, On Anger 3.36")
            }
        } else {
            Section("A note on the day") {
                TextField("", text: draft.note, axis: .vertical).lineLimit(3...8)
            }
        }
    }

    @ViewBuilder
    private func effort(_ draft: Binding<EveningDraft>) -> some View {
        Section {
            HStack(spacing: Tokens.s2) {
                ForEach(1...5, id: \.self) { value in
                    Chip(title: "\(value)", active: draft.wrappedValue.effort == value) {
                        draft.wrappedValue.effort = draft.wrappedValue.effort == value ? nil : value
                    }
                    .accessibilityLabel("Effort \(value) of 5")
                }
            }
        } header: {
            Text("Did I do my part?")
        } footer: {
            Text("Effort, not outcome. The result was never fully yours.")
        }
    }

    @ViewBuilder
    private func tasks(_ data: EveningData, _ draft: Binding<EveningDraft>) -> some View {
        if data.openTasks.isEmpty {
            Section { Text("No open tasks left for today.").foregroundStyle(Tokens.muted) }
        } else {
            Section {
                ForEach(data.openTasks) { task in
                    VStack(alignment: .leading, spacing: Tokens.s2) {
                        Text(task.title).font(.mBody)
                        HStack(spacing: Tokens.s2) {
                            ForEach(TaskDecision.allCases, id: \.self) { decision in
                                Chip(title: decision.label, active: draft.wrappedValue.decisions[task.id] == decision) {
                                    draft.wrappedValue.decisions[task.id] = decision
                                }
                            }
                        }
                    }
                    .padding(.vertical, Tokens.s1)
                }
            } header: {
                Text("Where does each open task go?")
            }
        }
    }

    @ViewBuilder
    private func finished(_ plan: Plan) -> some View {
        Section {
            Text("The day is closed.").font(.mBody)
            if let well = plan.reviewWell { LabeledContent("Did well", value: well) }
            if let effort = plan.effort { LabeledContent("Effort", value: "\(effort) of 5") }
        }
        Section { Button("Done") { dismiss() } }
    }

    // MARK: Data

    private func makeLoader() -> Loader<EveningData> {
        Loader { [app] () async throws(APIError) -> EveningData in
            guard let client = app.client else { throw .unauthorized }
            let today = app.today
            async let plan = client.result(API.plan(today))
            async let tasks = client.result(API.tasks(.today))
            let open = try await tasks.get().filter { $0.status == .open && $0.parentId == nil }
            return EveningData(plan: try await plan.get(), openTasks: open)
        }
    }

    private func key(_ name: String) -> String {
        if let existing = keys[name] { return existing }
        let new = UUID().uuidString
        keys[name] = new
        return new
    }

    /// Applies every task decision (absolute writes), then closes the day.
    private func finish(_ data: EveningData) async {
        guard let draft else { return }
        go(.finish, data)
        guard step == .finishing else { return }
        saveError = nil
        let today = app.today
        for task in data.openTasks {
            guard let decision = draft.decisions[task.id] else { continue }
            let result = await app.send(decision.endpoint(for: task.id, today: today), key: key("task-\(task.id)-\(decision.rawValue)"))
            if case .failure(let error) = result, error != .notFound {
                fail(error, data)
                return
            }
        }
        switch await app.send(API.savePlan(data.plan.date, body: draft.body(plan: data.plan)), key: key("plan-\(draftFingerprint(draft))")) {
        case .success(let saved):
            loader?.mutate { $0.plan = saved }
            go(.saveSucceeded, data)
            await RitualNotifications.reschedule(
                timeZone: app.timeZone, morning: app.prefs.morning, evening: app.prefs.evening,
                todayPlanned: saved.isPlanned, todayReviewed: saved.isReviewed
            )
            app.didChangeData()
        case .failure(let error):
            fail(error, data)
        }
    }

    private func fail(_ error: APIError, _ data: EveningData) {
        saveError = error
        go(.saveFailed, data)
        if case .conflict = error { Task { await loader?.load() } }
    }

    /// Same answers → same key (a retry); edited answers → a new key.
    private func draftFingerprint(_ draft: EveningDraft) -> String {
        var hasher = Hasher()
        hasher.combine(draft.well)
        hasher.combine(draft.short)
        hasher.combine(draft.next)
        hasher.combine(draft.effort)
        hasher.combine(draft.note)
        for (id, outcome) in draft.outcomes.sorted(by: { $0.key.uuidString < $1.key.uuidString }) {
            hasher.combine(id)
            hasher.combine(outcome.rawValue)
        }
        return String(hasher.finalize())
    }
}
