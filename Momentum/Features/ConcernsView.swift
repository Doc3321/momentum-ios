import MomentumKit
import SwiftUI

/// Concerns: sort a worry by what is up to you (Epictetus, *Enchiridion* 1).
/// Only actions the server will accept are offered (`ConcernMachine.available`).
struct ConcernsView: View {
    @Environment(AppModel.self) private var app
    @State private var loader: Loader<[Concern]>?
    @State private var newText = ""
    @State private var newId = UUID()
    @State private var writeError: APIError?
    @State private var acting: Concern?
    @State private var releasing: Concern?
    @State private var showResolved = false

    var body: some View {
        List {
            Section {
                HStack {
                    TextField("What's on your mind?", text: $newText, axis: .vertical)
                        .onSubmit { Task { await add() } }
                    Button { Task { await add() } } label: { Image(systemName: "arrow.up.circle.fill").font(.title2) }
                        .disabled(trimmedOrNil(newText) == nil)
                        .accessibilityLabel("Add concern")
                        .frame(minWidth: Tokens.target, minHeight: Tokens.target)
                }
            }
            .canvasRow()

            if let writeError { ErrorLine(error: writeError) { self.writeError = nil }.canvasRow() }

            if let loader {
                LoadView(state: loader.state, emptyMessage: "Write down a worry, then decide what part of it is up to you.",
                         unavailableMessage: "Concerns aren't available on your server yet.",
                         retry: { Task { await loader.load() } }) { concerns in
                    let open = concerns.filter { $0.status == .open }
                    let resolved = concerns.filter { $0.status != .open }
                    if !open.isEmpty {
                        Section { ForEach(open) { row($0) } } header: { SectionLabel(title: "To sort", count: open.count) }
                    }
                    if !resolved.isEmpty {
                        Section {
                            DisclosureGroup(isExpanded: $showResolved) {
                                ForEach(resolved) { row($0) }
                            } label: {
                                SectionLabel(title: "Resolved", count: resolved.count)
                            }
                        }
                    }
                }
                .canvasRow()
            }
        }
        .listStyle(.plain)
        .canvas()
        .navigationTitle("Concerns")
        .refreshable { await loader?.load() }
        .task {
            if loader == nil { loader = app.loader { API.concerns(status: "all") } }
            await loader?.load()
        }
        .sheet(item: $acting) { concern in
            ActSheet(concern: concern) { updated in replace(updated) }
                .presentationDetents([.medium])
        }
        .sheet(item: $releasing) { concern in
            ReleaseSheet(concern: concern) { updated in replace(updated) }
                .presentationDetents([.medium])
        }
    }

    @ViewBuilder
    private func row(_ concern: Concern) -> some View {
        VStack(alignment: .leading, spacing: Tokens.s2) {
            Text(concern.text).font(.mBody).foregroundStyle(concern.status == .open ? Tokens.foreground : Tokens.muted)
            if concern.status == .open {
                HStack(spacing: Tokens.s2) {
                    ForEach(ConcernControl.allCases, id: \.self) { control in
                        Chip(title: control.label, active: concern.control == control) {
                            Task { await sort(concern, control: concern.control == control ? nil : control) }
                        }
                    }
                }
            } else if let note = concern.releaseNote {
                Text("Let go: \(note)").font(.mMeta).foregroundStyle(Tokens.muted)
            } else if concern.status == .acted {
                Text("Became a task").font(.mMeta).foregroundStyle(Tokens.muted)
            }
            let actions = ConcernMachine.available(concern.status, control: concern.control)
            if !actions.isEmpty {
                HStack(spacing: Tokens.s3) {
                    ForEach(actions, id: \.self) { action in
                        Button(title(action)) {
                            switch action {
                            case .act: acting = concern
                            case .release: releasing = concern
                            case .reopen: Task { await reopen(concern) }
                            }
                        }
                        .buttonStyle(.glass)
                        .font(.mMeta.weight(.semibold))
                    }
                }
            }
        }
        .padding(.vertical, Tokens.s2)
        .swipeActions {
            Button(role: .destructive) { Task { await delete(concern) } } label: { Label("Delete", systemImage: "trash") }
        }
        .listRowBackground(Color.clear)
    }

    private func title(_ action: ConcernAction) -> String {
        switch action {
        case .act: "Do my part"
        case .release: "Let it go"
        case .reopen: "Reopen"
        }
    }

    private func replace(_ concern: Concern) {
        loader?.mutate { list in
            if let i = list.firstIndex(where: { $0.id == concern.id }) { list[i] = concern } else { list.insert(concern, at: 0) }
        }
    }

    private func add() async {
        guard let text = trimmedOrNil(newText) else { return }
        let id = newId
        switch await app.send(API.createConcern(id: id, text: String(text.prefix(500)))) {
        case .success(let concern):
            newText = ""
            newId = UUID()
            replace(concern)
            writeError = nil
        case .failure(let error):
            report(error)
        }
    }

    private func sort(_ concern: Concern, control: ConcernControl?) async {
        switch await app.send(API.sortConcern(concern.id, control: control, myPart: concern.myPart)) {
        case .success(let updated): replace(updated)
        case .failure(let error): report(error)
        }
    }

    private func reopen(_ concern: Concern) async {
        guard case .move = ConcernMachine.transition(concern.status, .reopen, control: concern.control) else { return }
        switch await app.send(API.reopenConcern(concern.id)) {
        case .success(let updated): replace(updated)
        case .failure(let error): report(error)
        }
    }

    private func delete(_ concern: Concern) async {
        loader?.mutate { $0.removeAll { $0.id == concern.id } }
        if case .failure(let error) = await app.send(API.deleteConcern(concern.id)), error != .notFound {
            report(error)
            await loader?.load()
        }
    }

    private func report(_ error: APIError) {
        if case .conflict = error { Task { await loader?.load() } }
        if error != .unauthorized { writeError = error }
    }
}

/// "Do my part": the concern becomes a task (control must be mine or partly).
struct ActSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let concern: Concern
    let onDone: (Concern) -> Void
    @State private var title = ""
    @State private var today = true
    @State private var submit: SubmitState = .editing
    @State private var taskId = UUID()

    var body: some View {
        NavigationStack {
            Form {
                Section("My part") { TextField("Task", text: $title, axis: .vertical) }
                Toggle("Due today", isOn: $today)
                if case .failed(let error) = submit { Text(error.userMessage).font(.mMeta).foregroundStyle(Tokens.destructive) }
            }
            .scrollContentBackground(.hidden)
            .background(Tokens.background)
            .navigationTitle("Do my part")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create task") { Task { await save() } }.disabled(submit == .submitting)
                }
            }
            .onAppear { title = concern.myPart ?? concern.text }
        }
    }

    private func save() async {
        guard case .move = ConcernMachine.transition(concern.status, .act, control: concern.control),
              case .move(let next) = SubmitMachine.transition(submit, .submit) else { return }
        submit = next
        // The task id is client-generated, so a retried "act" creates one task.
        switch await app.send(API.actOnConcern(concern.id, taskId: taskId, title: title, dueDate: today ? app.today : nil)) {
        case .success(let updated):
            submit = SubmitMachine.transition(submit, .succeeded).applied(to: submit)
            onDone(updated)
            app.didChangeData()
            dismiss()
        case .failure(let error):
            submit = SubmitMachine.transition(submit, .failed(error)).applied(to: submit)
        }
    }
}

/// "Let it go" with an optional one-line note (control must be not_mine or partly).
struct ReleaseSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let concern: Concern
    let onDone: (Concern) -> Void
    @State private var note = ""
    @State private var submit: SubmitState = .editing

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Why this isn't mine to carry", text: $note, axis: .vertical)
                } footer: {
                    Text("“Some things are up to us and some are not.” Epictetus, Enchiridion 1")
                }
                if case .failed(let error) = submit { Text(error.userMessage).font(.mMeta).foregroundStyle(Tokens.destructive) }
            }
            .scrollContentBackground(.hidden)
            .background(Tokens.background)
            .navigationTitle("Let it go")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Release") { Task { await save() } }.disabled(submit == .submitting || note.count > 280)
                }
            }
        }
    }

    private func save() async {
        guard case .move = ConcernMachine.transition(concern.status, .release, control: concern.control),
              case .move(let next) = SubmitMachine.transition(submit, .submit) else { return }
        submit = next
        switch await app.send(API.releaseConcern(concern.id, note: note)) {
        case .success(let updated):
            submit = SubmitMachine.transition(submit, .succeeded).applied(to: submit)
            onDone(updated)
            dismiss()
        case .failure(let error):
            submit = SubmitMachine.transition(submit, .failed(error)).applied(to: submit)
        }
    }
}
