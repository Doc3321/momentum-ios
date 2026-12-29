import MomentumKit
import SwiftUI

/// Meeting notes (read-only on iPhone; action items are created on the web).
struct NotesView: View {
    @Environment(AppModel.self) private var app
    let workspace: WorkspaceSummary
    @State private var loader: Loader<[MeetingNote]>?

    var body: some View {
        List {
            if let loader {
                LoadView(state: loader.state, emptyMessage: "No meeting notes yet.",
                         unavailableMessage: "Meeting notes aren't available on your server yet.",
                         retry: { Task { await loader.load() } }) { notes in
                    ForEach(notes) { note in
                        NavigationLink(value: WorkRoute.note(note.id)) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(note.title).font(.mBody)
                                Text(meta(note)).font(.mMeta).monospacedDigit().foregroundStyle(Tokens.muted)
                            }
                            .frame(minHeight: 52, alignment: .leading)
                        }
                        .listRowBackground(Color.clear)
                    }
                }
                .canvasRow()
            }
        }
        .listStyle(.plain)
        .canvas()
        .navigationTitle("Meeting notes")
        .refreshable { await loader?.load() }
        .task {
            if loader == nil {
                let id = workspace.id
                loader = app.loader { API.notes(workspace: id) }
            }
            await loader?.load()
        }
    }

    private func meta(_ note: MeetingNote) -> String {
        var parts: [String] = []
        if let held = note.heldOn { parts.append(DateText.relative(held, today: app.today)) }
        if let author = note.author?.displayName { parts.append(author) }
        if let count = note.actionCount ?? note.actionItems?.count, count > 0 { parts.append("\(count) action items") }
        return parts.joined(separator: " · ")
    }
}

struct NoteBox: LoadableContent {
    var note: MeetingNote
    var isEmptyContent: Bool { false }
}

struct NoteDetailView: View {
    @Environment(AppModel.self) private var app
    let noteId: UUID
    @State private var loader: Loader<NoteBox>?

    var body: some View {
        Form {
            if let loader {
                switch loader.state {
                case .loaded(let box), .loading(previous: let box?), .failed(_, previous: let box?):
                    let note = box.note
                    Section {
                        Text(note.title).font(.mTitleSmall)
                        if let held = note.heldOn {
                            Text("Held \(DateText.relative(held, today: app.today).lowercased())").font(.mMeta).foregroundStyle(Tokens.muted)
                        }
                    }
                    if let body = trimmedOrNil(note.body) {
                        Section { Text(body).font(.mBody).textSelection(.enabled) }
                    }
                    if let items = note.actionItems, !items.isEmpty {
                        Section("Action items") {
                            ForEach(items) { item in
                                NavigationLink(value: WorkRoute.item(item.id)) {
                                    HStack {
                                        Image(systemName: item.completedAt == nil ? "circle" : "checkmark.circle.fill")
                                            .foregroundStyle(item.completedAt == nil ? Tokens.faint : Tokens.success)
                                            .accessibilityHidden(true)
                                        Text(item.name)
                                        Spacer()
                                        if let due = item.dueDate {
                                            Text(DateText.relative(due, today: app.today)).font(.mCaption).monospacedDigit().foregroundStyle(Tokens.muted)
                                        }
                                    }
                                }
                            }
                        }
                    }
                case .failed(let error, previous: nil):
                    ErrorLine(error: error) { Task { await loader.load() } }
                case .idle, .loading(previous: nil), .empty:
                    ProgressView()
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Tokens.background)
        .navigationTitle("Note")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            if loader == nil {
                let id = noteId
                loader = Loader { [app] () async throws(APIError) -> NoteBox in
                    guard let client = app.client else { throw .unauthorized }
                    return NoteBox(note: try await client.send(API.note(id)))
                }
            }
            await loader?.load()
        }
    }
}

/// The shared decisions log: what we decided, why, who and when.
struct WorkDecisionsView: View {
    @Environment(AppModel.self) private var app
    let workspace: WorkspaceSummary
    @State private var loader: Loader<[WorkDecision]>?
    @State private var query = ""
    @State private var adding = false

    var body: some View {
        List {
            if let loader {
                LoadView(state: loader.state, emptyMessage: query.isEmpty ? "No decisions recorded yet." : "No decisions match.",
                         unavailableMessage: "The decisions log isn't available on your server yet.",
                         emptyActionTitle: workspace.role.canWrite && query.isEmpty ? "Record a decision" : nil,
                         emptyAction: { adding = true },
                         retry: { Task { await loader.load() } }) { decisions in
                    ForEach(decisions) { decision in
                        VStack(alignment: .leading, spacing: Tokens.s1) {
                            Text(decision.title).font(.mBody.weight(.semibold))
                            Text(decision.decision).font(.mBodySmall)
                            if let rationale = trimmedOrNil(decision.rationale) {
                                Text(rationale).font(.mMeta).foregroundStyle(Tokens.muted)
                            }
                            Text([decision.author?.displayName, decision.decidedOn.map { DateText.relative($0, today: app.today) }]
                                .compactMap { $0 }.joined(separator: " · "))
                                .font(.mCaption).foregroundStyle(Tokens.faint)
                        }
                        .padding(.vertical, Tokens.s2)
                        .listRowBackground(Color.clear)
                    }
                }
                .canvasRow()
            }
        }
        .listStyle(.plain)
        .canvas()
        .navigationTitle("Decisions")
        .searchable(text: $query)
        .onSubmit(of: .search) { reload() }
        .onChange(of: query) { _, new in if new.isEmpty { reload() } }
        .refreshable { await loader?.load() }
        .toolbar {
            if workspace.role.canWrite {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { adding = true } label: { Image(systemName: "plus") }.accessibilityLabel("Record a decision")
                }
            }
        }
        .task {
            if loader == nil { reload() }
        }
        .sheet(isPresented: $adding) {
            NewWorkDecision(workspace: workspace) { decision in loader?.mutate { $0.insert(decision, at: 0) } }
        }
    }

    private func reload() {
        let id = workspace.id
        let q = query
        loader = app.loader { API.workDecisions(workspace: id, query: q) }
        Task { await loader?.load() }
    }
}

struct NewWorkDecision: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let workspace: WorkspaceSummary
    let onCreate: (WorkDecision) -> Void
    @State private var title = ""
    @State private var decision = ""
    @State private var rationale = ""
    @State private var decidedOn = Date()
    @State private var submit: SubmitState = .editing
    @State private var id = UUID()

    var body: some View {
        NavigationStack {
            Form {
                TextField("Title", text: $title)
                Section("What we decided") { TextField("", text: $decision, axis: .vertical).lineLimit(2...6) }
                Section("Why") { TextField("", text: $rationale, axis: .vertical).lineLimit(2...6) }
                DatePicker("Decided on", selection: $decidedOn, displayedComponents: .date)
                if case .failed(let error) = submit { Text(error.userMessage).font(.mMeta).foregroundStyle(Tokens.destructive) }
            }
            .scrollContentBackground(.hidden)
            .background(Tokens.background)
            .navigationTitle("New decision")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { Task { await save() } }
                        .disabled(trimmedOrNil(title) == nil || trimmedOrNil(decision) == nil || submit == .submitting)
                }
            }
        }
    }

    private func save() async {
        guard let title = trimmedOrNil(title), let text = trimmedOrNil(decision),
              case .move(let next) = SubmitMachine.transition(submit, .submit) else { return }
        submit = next
        let endpoint = API.createWorkDecision(
            workspace: workspace.id, id: id, title: String(title.prefix(200)), decision: String(text.prefix(4000)),
            rationale: rationale, decidedOn: LocalDate(decidedOn, in: app.timeZone)
        )
        switch await app.send(endpoint) {
        case .success(let created):
            submit = SubmitMachine.transition(submit, .succeeded).applied(to: submit)
            onCreate(created)
            dismiss()
        case .failure(let error):
            submit = SubmitMachine.transition(submit, .failed(error)).applied(to: submit)
        }
    }
}
