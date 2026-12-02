import MomentumKit
import SwiftUI

/// Decisions: decide deliberately — intuition first, then alternatives, a
/// pre-mortem (Seneca, *Letters* 91; Klein) and a later review.
struct DecisionsView: View {
    @Environment(AppModel.self) private var app
    @State private var loader: Loader<[Decision]>?
    @State private var creating = false
    @State private var reviewing: Decision?

    var body: some View {
        List {
            if let loader {
                LoadView(state: loader.state, emptyMessage: "Record a decision before you make it, so you can check your judgement later.",
                         emptyActionTitle: "New decision", emptyAction: { creating = true },
                         retry: { Task { await loader.load() } }) { decisions in
                    let today = app.today
                    let due = decisions.filter { $0.isDueForReview(today: today) }
                    let open = decisions.filter { !$0.isReviewed && !$0.isDueForReview(today: today) }
                    let reviewed = decisions.filter(\.isReviewed)
                    if !due.isEmpty { Section { ForEach(due) { row($0) } } header: { SectionLabel(title: "Due for review", count: due.count) } }
                    if !open.isEmpty { Section { ForEach(open) { row($0) } } header: { SectionLabel(title: "Open", count: open.count) } }
                    if !reviewed.isEmpty { Section { ForEach(reviewed) { row($0) } } header: { SectionLabel(title: "Reviewed", count: reviewed.count) } }
                }
                .canvasRow()
            }
        }
        .listStyle(.plain)
        .canvas()
        .navigationTitle("Decisions")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { creating = true } label: { Image(systemName: "plus") }.accessibilityLabel("New decision")
            }
        }
        .refreshable { await loader?.load() }
        .task {
            if loader == nil { loader = app.loader { API.decisions() } }
            await loader?.load()
        }
        .sheet(isPresented: $creating) {
            DecisionEditor(supportsPremortem: loader?.value?.first?.supportsPremortem ?? true) { decision in
                loader?.mutate { $0.insert(decision, at: 0) }
            }
        }
        .sheet(item: $reviewing) { decision in
            DecisionReview(decision: decision) { updated in
                loader?.mutate { list in
                    if let i = list.firstIndex(where: { $0.id == updated.id }) { list[i] = updated }
                }
            }
        }
    }

    @ViewBuilder
    private func row(_ decision: Decision) -> some View {
        NavigationLink {
            DecisionDetail(decision: decision) { reviewing = decision }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(decision.title).font(.mBody)
                Text(meta(decision)).font(.mMeta).monospacedDigit().foregroundStyle(Tokens.muted)
            }
            .frame(minHeight: 52)
        }
        .listRowBackground(Color.clear)
    }

    private func meta(_ d: Decision) -> String {
        var parts: [String] = []
        if let choice = d.choice { parts.append(choice) }
        if let c = d.confidence { parts.append("\(Int((c * 100).rounded()))% sure") }
        if let review = d.reviewOn, !d.isReviewed { parts.append("review \(DateText.relative(review, today: app.today).lowercased())") }
        if let outcome = d.outcomeVsExpectation { parts.append(outcome.label.lowercased()) }
        return parts.isEmpty ? d.createdAt.formatted(date: .abbreviated, time: .omitted) : parts.joined(separator: " · ")
    }
}

struct DecisionDetail: View {
    let decision: Decision
    let onReview: () -> Void

    var body: some View {
        Form {
            field("Context", decision.context)
            field("First intuition", decision.initialIntuition.map { i in
                decision.intuitionConfidence.map { "\(i) (\(Int(($0 * 100).rounded()))%)" } ?? i
            })
            if !decision.alternatives.isEmpty {
                Section("Alternatives") { ForEach(decision.alternatives, id: \.self) { Text($0) } }
            }
            field("Expected outcome", decision.expectedOutcome)
            field("Choice", decision.choice)
            field("A year from now this failed. Why?", decision.premortem)
            field("If it fails, I will", decision.ifItFails)
            if decision.isReviewed {
                field("What happened", decision.actualOutcome)
                field("Compared with expectations", decision.outcomeVsExpectation?.label)
                field("Reflection", decision.reflection)
            } else {
                Section { Button("Review now", action: onReview) }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Tokens.background)
        .navigationTitle(decision.title)
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private func field(_ title: String, _ value: String?) -> some View {
        if let value = trimmedOrNil(value) {
            Section(title) { Text(value).font(.mBody) }
        }
    }
}

struct DecisionEditor: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let supportsPremortem: Bool
    let onCreate: (Decision) -> Void

    @State private var draft = DecisionDraft()
    @State private var alternativesText = ""
    @State private var intuitionConfidence = 0.6
    @State private var confidence = 0.6
    @State private var hasReview = true
    @State private var reviewDate = Calendar.current.date(byAdding: .month, value: 1, to: Date()) ?? Date()
    @State private var submit: SubmitState = .editing

    var body: some View {
        NavigationStack {
            Form {
                Section("Decision") {
                    TextField("What are you deciding?", text: $draft.title, axis: .vertical)
                    TextField("Context", text: $draft.context, axis: .vertical).lineLimit(2...5)
                }
                Section {
                    TextField("Your gut answer, before analysis", text: $draft.intuition, axis: .vertical)
                    confidenceSlider("Intuition confidence", $intuitionConfidence)
                } header: { Text("Intuition first") }
                Section {
                    TextField("One per line", text: $alternativesText, axis: .vertical).lineLimit(2...6)
                } header: { Text("Alternatives") }
                Section("Deliberate") {
                    TextField("What do you expect to happen?", text: $draft.expectedOutcome, axis: .vertical)
                    TextField("Your choice", text: $draft.choice, axis: .vertical)
                    confidenceSlider("Confidence", $confidence)
                }
                if supportsPremortem {
                    Section {
                        TextField("It is a year from now and this failed. Why?", text: $draft.premortem, axis: .vertical).lineLimit(2...6)
                        TextField("If it fails, I will…", text: $draft.ifItFails, axis: .vertical).lineLimit(2...4)
                    } header: { Text("Pre-mortem") } footer: { Text("Seneca, Letters 91: rehearse what could go wrong before it does.") }
                }
                Section {
                    Toggle("Review later", isOn: $hasReview)
                    if hasReview { DatePicker("Review on", selection: $reviewDate, displayedComponents: .date) }
                }
                if case .failed(let error) = submit { Text(error.userMessage).font(.mMeta).foregroundStyle(Tokens.destructive) }
            }
            .scrollContentBackground(.hidden)
            .background(Tokens.background)
            .navigationTitle("New decision")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { Task { await save() } }.disabled(!draft.isValid || submit == .submitting)
                }
            }
        }
    }

    private func confidenceSlider(_ title: String, _ value: Binding<Double>) -> some View {
        VStack(alignment: .leading) {
            HStack {
                Text(title)
                Spacer()
                Text("\(Int((value.wrappedValue * 100).rounded()))%").monospacedDigit().foregroundStyle(Tokens.muted)
            }
            Slider(value: value, in: 0...1, step: 0.05).accessibilityLabel(title)
        }
    }

    private func save() async {
        guard case .move(let next) = SubmitMachine.transition(submit, .submit) else { return }
        submit = next
        var body = draft
        body.alternatives = alternativesText.split(separator: "\n").map(String.init)
        body.intuitionConfidence = trimmedOrNil(draft.intuition) == nil ? nil : intuitionConfidence
        body.confidence = trimmedOrNil(draft.choice) == nil ? nil : confidence
        body.reviewOn = hasReview ? LocalDate(reviewDate, in: app.timeZone) : nil
        var result = await app.send(API.createDecision(body, includePremortem: supportsPremortem))
        // An older server rejects the pre-mortem fields as unknown: retry without them.
        if supportsPremortem, case .failure(.validation(_, let fields)) = result, fields.isEmpty {
            result = await app.send(API.createDecision(body, includePremortem: false))
        }
        switch result {
        case .success(let decision):
            submit = SubmitMachine.transition(submit, .succeeded).applied(to: submit)
            onCreate(decision)
            dismiss()
        case .failure(let error):
            submit = SubmitMachine.transition(submit, .failed(error)).applied(to: submit)
        }
    }
}

struct DecisionReview: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let decision: Decision
    let onDone: (Decision) -> Void
    @State private var actual = ""
    @State private var comparison: OutcomeComparison?
    @State private var reflection = ""
    @State private var submit: SubmitState = .editing

    var body: some View {
        NavigationStack {
            Form {
                if let expected = decision.expectedOutcome { Section("You expected") { Text(expected).foregroundStyle(Tokens.muted) } }
                Section("What actually happened?") { TextField("", text: $actual, axis: .vertical).lineLimit(2...6) }
                Section("Compared with what you expected") {
                    Picker("Outcome", selection: $comparison) {
                        Text("Not set").tag(OutcomeComparison?.none)
                        ForEach(OutcomeComparison.allCases, id: \.self) { Text($0.label).tag(OutcomeComparison?.some($0)) }
                    }
                    .pickerStyle(.segmented)
                }
                Section("What did you learn about your judgement?") { TextField("", text: $reflection, axis: .vertical).lineLimit(2...6) }
                if case .failed(let error) = submit { Text(error.userMessage).font(.mMeta).foregroundStyle(Tokens.destructive) }
            }
            .scrollContentBackground(.hidden)
            .background(Tokens.background)
            .navigationTitle("Review")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { Task { await save() } }.disabled(trimmedOrNil(actual) == nil || submit == .submitting)
                }
            }
        }
    }

    private func save() async {
        guard let actual = trimmedOrNil(actual), case .move(let next) = SubmitMachine.transition(submit, .submit) else { return }
        submit = next
        switch await app.send(API.reviewDecision(decision.id, actualOutcome: actual, comparison: comparison, reflection: reflection)) {
        case .success(let updated):
            submit = SubmitMachine.transition(submit, .succeeded).applied(to: submit)
            onDone(updated)
            dismiss()
        case .failure(let error):
            submit = SubmitMachine.transition(submit, .failed(error)).applied(to: submit)
        }
    }
}
