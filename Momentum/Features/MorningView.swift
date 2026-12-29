import MomentumKit
import SwiftUI

/// Morning: plan the day and premeditate (Marcus Aurelius, *Meditations* 2.1;
/// Seneca, *On Tranquillity* 13 for the reserve clause).
struct MorningView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var loader: Loader<PlanBox>?
    @State private var draft: MorningDraft?
    @State private var submit: SubmitState = .editing
    @State private var key = UUID().uuidString

    var body: some View {
        Form {
            if let loader {
                switch loader.state {
                case .loaded(let box), .loading(previous: let box?), .failed(_, previous: let box?):
                    if let error = loader.state.error { ErrorLine(error: error) { Task { await loader.load() } } }
                    form(plan: box.plan)
                case .failed(let error, previous: nil):
                    ErrorLine(error: error) { Task { await loader.load() } }
                case .idle, .loading(previous: nil), .empty:
                    ProgressView()
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Tokens.background)
        .navigationTitle("Morning")
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") { Task { await save() } }
                    .disabled(draft?.isValid != true || submit == .submitting)
            }
        }
        .task {
            if loader == nil {
                loader = .plan(app, date: app.today)
            }
            await loader?.load()
            if draft == nil, let plan = loader?.value?.plan { draft = MorningDraft(plan: plan) }
        }
    }

    @ViewBuilder
    private func form(plan: Plan) -> some View {
        if let binding = Binding($draft) {
            Section {
                TextField("One line for how you want to meet today", text: binding.intention, axis: .vertical)
                    .lineLimit(1...3)
            } header: {
                Text("Intention")
            } footer: {
                if let load = plan.load, load.tasksTotal > 0 {
                    Text("\(load.tasksTotal - load.tasksDone) open today · \(load.plannedMinutes) min estimated\(load.carryover > 0 ? " · \(load.carryover) carried over" : "")")
                        .monospacedDigit()
                }
            }

            Section("Capacity") {
                Stepper(value: binding.capacityMinutes, in: PlanLimits.capacityRange, step: 30) {
                    Text("\(binding.wrappedValue.capacityMinutes / 60) h \(binding.wrappedValue.capacityMinutes % 60) min of focused work")
                        .monospacedDigit()
                }
            }

            if plan.supportsPractice {
                Section {
                    ForEach(binding.lines) { $line in
                        VStack(alignment: .leading, spacing: Tokens.s2) {
                            TextField("If this happens…", text: $line.obstacle, axis: .vertical)
                            TextField("…I will", text: Binding($line.response, replacingNilWith: ""), axis: .vertical)
                                .foregroundStyle(Tokens.muted)
                        }
                        .padding(.vertical, Tokens.s1)
                    }
                    .onDelete { draft?.lines.remove(atOffsets: $0) }
                    if binding.wrappedValue.lines.count < PremeditationLine.maxPerDay {
                        Button("Add an obstacle", systemImage: "plus") {
                            draft?.lines.append(PremeditationLine(obstacle: ""))
                        }
                    }
                } header: {
                    Text("What could get in the way?")
                } footer: {
                    Text("Up to three “if this happens, I will” lines. You'll see them again tonight.")
                }

                Section {
                    TextField("…unless the bank call moves", text: binding.reserveClause)
                } header: {
                    Text("Reserve clause")
                } footer: {
                    Text("Plans held with a reserve: “I will, if nothing prevents it.” Seneca, On Tranquillity 13.")
                }
            }

            if case .failed(let error) = submit {
                Text(error.userMessage).font(.mMeta).foregroundStyle(Tokens.destructive)
            }
            if plan.isPlanned {
                Text("Planned. Saving again updates it.").font(.mMeta).foregroundStyle(Tokens.muted)
            }
        }
    }

    private func save() async {
        guard let draft, let plan = loader?.value?.plan, draft.isValid,
              case .move(let next) = SubmitMachine.transition(submit, .submit) else { return }
        submit = next
        switch await app.send(API.savePlan(plan.date, body: draft.body(supportsPractice: plan.supportsPractice)), key: key) {
        case .success(let saved):
            submit = SubmitMachine.transition(submit, .succeeded).applied(to: submit)
            loader?.mutate { $0.plan = saved }
            await RitualNotifications.reschedule(
                timeZone: app.timeZone, morning: app.prefs.morning, evening: app.prefs.evening,
                todayPlanned: saved.isPlanned, todayReviewed: saved.isReviewed
            )
            app.didChangeData()
            dismiss()
        case .failure(let error):
            submit = SubmitMachine.transition(submit, .failed(error)).applied(to: submit)
            key = UUID().uuidString
            if case .conflict = error { await loader?.load() }
        }
    }
}

/// `Plan` wrapped so it can be a `LoadableContent` (a plan is never "empty").
struct PlanBox: LoadableContent {
    var plan: Plan
    var isEmptyContent: Bool { false }
}

extension Loader where Value == PlanBox {
    static func plan(_ app: AppModel, date: LocalDate) -> Loader<PlanBox> {
        Loader(fetch: { [weak app] () async throws(APIError) -> PlanBox in
            guard let client = app?.client else { throw .unauthorized }
            return PlanBox(plan: try await client.send(API.plan(date)))
        })
    }
}

extension Binding {
    /// A non-optional binding over an optional string, writing nil for "".
    init(_ source: Binding<String?>, replacingNilWith empty: String) where Value == String {
        self.init(get: { source.wrappedValue ?? empty }, set: { source.wrappedValue = $0.isEmpty ? nil : $0 })
    }
}
