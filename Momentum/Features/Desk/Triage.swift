import MomentumKit
import SwiftUI

/// Everything overdue, one card at a time. Swipe right: done. Swipe left: tomorrow. The rest is under the thumb.
struct TriageSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var queue: [Job] = []
    @State private var total = 0
    /// What was decided so far, in order. It is saved when the sheet closes, as one action.
    @State private var decided: [(job: Job, edit: Edit)] = []
    @State private var drag: CGFloat = 0
    @State private var leaving: CGFloat = -1
    @State private var saved = false

    private var days: Days { app.desk.days }

    var body: some View {
        FittedSheet {
            VStack(spacing: 0) {
                HStack {
                    Text("\(min(decided.count + 1, max(total, 1))) of \(total)").font(.subheadline).monospacedDigit().foregroundStyle(Tokens.faint)
                    Spacer()
                    Button("Undo") { back() }.buttonStyle(SmallPill())
                        .opacity(decided.isEmpty ? 0 : 1).disabled(decided.isEmpty)
                }
                .padding(.leading, Tokens.s5).padding(.trailing, Tokens.s3)
                ZStack {
                    ForEach(queue.prefix(2).reversed()) { job in card(job, top: job.id == queue.first?.id) }
                }
                .frame(height: 148)
                .padding(.horizontal, Tokens.gutter).padding(.top, Tokens.s1).padding(.bottom, Tokens.s3)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Tokens.s2), count: 3), spacing: Tokens.s2) {
                    choice("Today", nil) { DeskModel.setDue($0, days.today) }
                    choice("Tomorrow", DeskText.weekday(days.tomorrow)) { DeskModel.setDue($0, days.tomorrow) }
                    choice("Next week", DeskText.short(days.nextWeek)) { DeskModel.setDue($0, days.nextWeek) }
                    choice("No date", nil) { DeskModel.setDue($0, nil) }
                    choice("Delete", nil, tint: Tokens.destructive) { $0.projectId == nil ? .deleteTask($0.id) : .deleteItem($0.id) }
                    choice("Done", nil, tint: Tokens.onSuccess, fill: Tokens.success, right: true, done)
                }
                .padding(.horizontal, Tokens.gutter)
                Button(queue.count > 1 ? "No date for all \(queue.count)" : "No date for this one") {
                    decided += queue.map { ($0, DeskModel.setDue($0, nil)) }
                    queue = []
                    dismiss()
                }
                .font(.subheadline.weight(.semibold)).foregroundStyle(Tokens.signal)
                .frame(maxWidth: .infinity, minHeight: 48)
                .buttonStyle(.plain)
            }
        }
        .onAppear {
            guard total == 0 else { return }
            queue = (app.desk.book?.overdue(days) ?? []).filter { app.desk.canEdit($0) }
            total = queue.count
        }
        .onDisappear(perform: save)
    }

    private func done(_ job: Job) -> Edit { job.projectId == nil ? .completeTask(job.id) : .completeItem(job.id) }

    private func card(_ job: Job, top: Bool) -> some View {
        VStack(alignment: .leading) {
            Text(job.title).natural().font(.title2.weight(.semibold)).foregroundStyle(Tokens.foreground).lineLimit(3)
            Spacer(minLength: 0)
            HStack {
                Text("\(DeskText.count(days.late(job))) late").font(.footnote).foregroundStyle(Tokens.warning)
                Spacer()
                if top, drag != 0 {
                    Text(drag > 0 ? "Done" : "Tomorrow").font(.subheadline.weight(.semibold)).foregroundStyle(Tokens.signal)
                        .opacity(min(1, abs(drag) / 90))
                }
            }
        }
        .padding(.horizontal, 22).padding(.vertical, 18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(Tokens.quiet, in: RoundedRectangle(cornerRadius: Tokens.radiusPanel, style: .continuous))
        .offset(x: top ? drag : 0)
        .rotationEffect(.degrees(top ? drag / 40 : 0))
        .gesture(HorizontalPan(enabled: top, onChange: { drag = $0 }) { speed in
            let rest = drag + (speed ?? 0) * 0.099
            if speed != nil, abs(rest) > 130 {
                decide(job, rest > 0 ? done(job) : DeskModel.setDue(job, days.tomorrow), right: rest > 0)
            } else {
                withAnimation(Tokens.glide) { drag = 0 }
            }
        })
        .transition(.asymmetric(insertion: .opacity, removal: .offset(x: leaving * 460).combined(with: .opacity)))
        .accessibilityElement(children: .combine)
        .accessibilityHidden(!top)
    }

    private func choice(_ title: String, _ detail: String?, tint: Color = Tokens.foreground, fill: Color = Tokens.quiet, right: Bool = false,
                        _ edit: @escaping (Job) -> Edit) -> some View {
        Button { if let job = queue.first { decide(job, edit(job), right: right) } } label: {
            VStack(spacing: 3) {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(tint)
                if let detail { Text(detail).font(.footnote).foregroundStyle(Tokens.muted) }
            }
            .frame(maxWidth: .infinity, minHeight: 60)
            .background(fill, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("triage.\(title)")
    }

    private func decide(_ job: Job, _ edit: Edit, right: Bool) {
        guard queue.first?.id == job.id else { return }
        leaving = right ? 1 : -1
        withAnimation(Tokens.glide) {
            decided.append((job, edit))
            queue.removeFirst()
        }
        drag = 0
        if queue.isEmpty { dismiss() }
    }

    private func back() {
        guard let last = decided.popLast() else { return }
        withAnimation(Tokens.glide) { queue.insert(last.job, at: 0) }
    }

    private func save() {
        guard !saved, !decided.isEmpty else { return }
        saved = true
        withAnimation(Tokens.glide) { app.desk.act("\(decided.count) cleared", decided.map(\.edit)) }
    }
}

/// My own list, to give things away from. It is sent when the sheet closes, so changing my mind sends nothing.
struct GiveSheet: View {
    @Environment(AppModel.self) private var app
    @State private var jobs: [Job] = []
    @State private var chosen: Set<UUID> = []

    var body: some View {
        if let person = app.desk.partner {
            NavigationStack {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        if jobs.isEmpty { QuietLine("Nothing of yours can be handed over.") }
                        ForEach(jobs) { job in row(job, person) }
                    }
                }
                .background(Tokens.elevated)
                .navigationTitle("Hand to \(person.inSentence)")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("New task") { app.sheet = .capture(CapturePreset(person: person.id)) }
                    }
                }
            }
            .presentationDetents([.large])
            .deskSheet()
            .onAppear {
                guard jobs.isEmpty, let book = app.desk.book else { return }
                // Work in projects first: that is what is usually handed over.
                jobs = book.mine.filter { !book.waitsOnMe($0) && !$0.staysPrivate && app.desk.canEdit($0) }
                    .sorted { ($0.projectId == nil ? 1 : 0, $0.due ?? .init(year: 9999, month: 1, day: 1)!) < ($1.projectId == nil ? 1 : 0, $1.due ?? .init(year: 9999, month: 1, day: 1)!) }
            }
            .onDisappear { save(person) }
        }
    }

    private func row(_ job: Job, _ person: DeskPerson) -> some View {
        let on = chosen.contains(job.id)
        return Button { if on { chosen.remove(job.id) } else { chosen.insert(job.id) } } label: {
            HStack(spacing: Tokens.s3) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(job.title).natural().font(.body).foregroundStyle(Tokens.foreground).lineLimit(2)
                    Text(place(job, on, person)).font(.footnote).foregroundStyle(Tokens.faint)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Text(on ? "Giving" : "Give").font(.subheadline.weight(on ? .semibold : .regular))
                    .foregroundStyle(on ? Tokens.onSignal : Tokens.foreground)
                    .padding(.horizontal, 14).frame(minHeight: 36)
                    .background(on ? Tokens.signal : Tokens.quiet, in: Capsule())
            }
            .gutter().padding(.vertical, Tokens.s2)
            .frame(minHeight: 56)
            .contentShape(Rectangle())
            .overlay(alignment: .bottom) { Rectangle().fill(Tokens.border).frame(height: 0.5).padding(.leading, Tokens.s5) }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    /// A private task moves to a project, and it says which one before that happens.
    private func place(_ job: Job, _ on: Bool, _ person: DeskPerson) -> String {
        guard let book = app.desk.book else { return "" }
        let after = given(job, to: person, in: book).project.flatMap { book.project($0)?.name } ?? ""
        let now = book.project(job.projectId)?.name ?? "Only you see it"
        return on && after != now ? "Moves to \(after)" : now
    }

    private func given(_ job: Job, to person: DeskPerson, in book: Book) -> Draft {
        var draft = Draft(job)
        draft.give(to: person.id, in: book, last: app.prefs.lastProject)
        return draft
    }

    private func save(_ person: DeskPerson) {
        guard let book = app.desk.book, !chosen.isEmpty else { return }
        let edits = jobs.filter { chosen.contains($0.id) }.flatMap { given($0, to: person, in: book).edits(from: $0, me: book.me).edits }
        let label = chosen.count == 1 ? "Handed to \(person.inSentence)" : "\(chosen.count) handed to \(person.inSentence)"
        chosen = []
        withAnimation(Tokens.glide) { app.desk.act(label, edits) }
    }
}
