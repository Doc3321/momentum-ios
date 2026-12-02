import MomentumKit
import SwiftUI
import WidgetKit

/// Capture: one line plus a When chip (Inbox / Today / Tomorrow / Someday).
/// The task id is generated here, so a retried save never creates a duplicate.
struct QuickAddSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var when: When = .inbox
    @State private var submit: SubmitState = .editing
    @State private var taskId = UUID()
    @State private var added: [String] = []
    @FocusState private var focused: Bool

    enum When: String, CaseIterable { case inbox = "Inbox", today = "Today", tomorrow = "Tomorrow", someday = "Someday" }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: Tokens.s4) {
                TextField("What needs doing?", text: $title, axis: .vertical)
                    .font(.mTitleSmall)
                    .focused($focused)
                    .submitLabel(.done)
                    .onSubmit { Task { await save() } }
                    .padding(Tokens.s3)
                    .background(Tokens.sunken, in: RoundedRectangle(cornerRadius: Tokens.radiusPanel))
                    .onChange(of: title) { _, _ in
                        if case .failed = submit { submit = SubmitMachine.transition(submit, .edit).applied(to: submit) }
                    }

                HStack(spacing: Tokens.s2) {
                    ForEach(When.allCases, id: \.self) { option in
                        Chip(title: option.rawValue, active: when == option) { when = option }
                    }
                }

                if case .failed(let error) = submit {
                    ErrorLine(error: error) { Task { await save() } }
                }

                if !added.isEmpty {
                    VStack(alignment: .leading, spacing: Tokens.s1) {
                        SectionLabel(title: "Added", count: added.count)
                        ForEach(added.suffix(3), id: \.self) { Text($0).font(.mMeta).foregroundStyle(Tokens.muted) }
                    }
                }
                Spacer()
            }
            .padding(Tokens.gutter)
            .background(Tokens.elevated)
            .navigationTitle("Capture")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") { Task { await save() } }
                        .disabled(trimmedOrNil(title) == nil || submit == .submitting)
                }
            }
            .onAppear { focused = true }
        }
    }

    private func save() async {
        guard let text = trimmedOrNil(title), case .move(let next) = SubmitMachine.transition(submit, .submit) else { return }
        submit = next
        let today = app.today
        let due: LocalDate? = switch when {
        case .inbox, .someday: nil
        case .today: today
        case .tomorrow: today.adding(days: 1)
        }
        let result = await app.send(API.createTask(id: taskId, title: String(text.prefix(500)), dueDate: due, someday: when == .someday))
        switch result {
        case .success:
            submit = SubmitMachine.transition(submit, .succeeded).applied(to: submit)
            added.append(text)
            title = ""
            taskId = UUID()
            submit = SubmitMachine.transition(submit, .edit).applied(to: submit)
            app.didChangeData()
        case .failure(let error):
            // Retrying keeps the same task id: the server ignores a duplicate create.
            submit = SubmitMachine.transition(submit, .failed(error)).applied(to: submit)
        }
    }
}
