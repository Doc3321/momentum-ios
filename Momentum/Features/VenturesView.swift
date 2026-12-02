import MomentumKit
import SwiftUI

/// Ventures: the portfolio of projects, each with a status and its next step.
struct VenturesView: View {
    @Environment(AppModel.self) private var app
    @State private var loader: Loader<[Venture]>?
    @State private var editing: Venture?

    var body: some View {
        List {
            if let loader {
                LoadView(state: loader.state, emptyMessage: "No ventures yet. Projects you create on the web appear here.",
                         retry: { Task { await loader.load() } }) { ventures in
                    ForEach(VentureStatus.allCases, id: \.self) { status in
                        let rows = ventures.filter { $0.status == status }
                        if !rows.isEmpty {
                            Section {
                                ForEach(rows) { venture in
                                    Button { editing = venture } label: { row(venture) }
                                        .buttonStyle(.plain)
                                        .listRowBackground(Color.clear)
                                }
                            } header: { SectionLabel(title: status.label, count: rows.count) }
                        }
                    }
                }
                .canvasRow()
            }
        }
        .listStyle(.plain)
        .canvas()
        .navigationTitle("Ventures")
        .refreshable { await loader?.load() }
        .task {
            if loader == nil { loader = app.loader { API.portfolio() } }
            await loader?.load()
        }
        .sheet(item: $editing) { venture in
            VentureEditor(venture: venture) { updated in
                loader?.mutate { list in
                    if let i = list.firstIndex(where: { $0.id == updated.id }) { list[i] = updated }
                }
            }
            .presentationDetents([.medium])
        }
    }

    private func row(_ v: Venture) -> some View {
        HStack(spacing: Tokens.s3) {
            Circle().fill(Tokens.color(hex: v.color)).frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 2) {
                Text(v.name).font(.mBody).foregroundStyle(Tokens.foreground)
                Text(v.nextStep ?? "No next step").font(.mMeta).foregroundStyle(v.nextStep == nil ? Tokens.faint : Tokens.muted)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text("\(v.openTasks) open").font(.mMeta).monospacedDigit().foregroundStyle(Tokens.muted)
                if v.overdueTasks > 0 {
                    Text("\(v.overdueTasks) overdue").font(.mCaption).monospacedDigit().foregroundStyle(Tokens.destructive)
                }
            }
        }
        .frame(minHeight: 52)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityHint("Edit status and next step")
    }
}

struct VentureEditor: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let venture: Venture
    let onSave: (Venture) -> Void
    @State private var status: VentureStatus = .active
    @State private var nextStep = ""
    @State private var submit: SubmitState = .editing

    var body: some View {
        NavigationStack {
            Form {
                Picker("Status", selection: $status) {
                    ForEach(VentureStatus.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                TextField("Next step", text: $nextStep, axis: .vertical)
                if case .failed(let error) = submit { Text(error.userMessage).font(.mMeta).foregroundStyle(Tokens.destructive) }
            }
            .scrollContentBackground(.hidden)
            .background(Tokens.background)
            .navigationTitle(venture.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { Task { await save() } }.disabled(submit == .submitting)
                }
            }
            .onAppear {
                status = venture.status
                nextStep = venture.nextStep ?? ""
            }
        }
    }

    private func save() async {
        guard case .move(let next) = SubmitMachine.transition(submit, .submit) else { return }
        submit = next
        switch await app.send(API.saveVenture(venture.projectId, status: status, nextStep: nextStep)) {
        case .success(let updated):
            submit = SubmitMachine.transition(submit, .succeeded).applied(to: submit)
            onSave(updated)
            dismiss()
        case .failure(let error):
            submit = SubmitMachine.transition(submit, .failed(error)).applied(to: submit)
        }
    }
}
