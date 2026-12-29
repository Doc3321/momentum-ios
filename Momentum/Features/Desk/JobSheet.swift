import MomentumKit
import SwiftUI

/// One task. Everything can be changed in place; closing the sheet saves it, with Undo.
struct JobSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    /// Changes when the task goes between private and shared.
    @State var id: UUID
    @State private var job: Job?
    @State private var draft: Draft?
    @State private var updates: [ItemUpdate] = []
    /// The notes of a shared task are on the server; until they are here they can't be changed.
    @State private var notesReady = false
    @State private var message = ""
    @State private var ended = false
    @FocusState private var typing: Bool

    private var desk: DeskModel { app.desk }

    var body: some View {
        FittedSheet {
            if let job, let draft, let book = desk.book {
                content(job, draft, book)
            } else if desk.book == nil {
                ProgressView().frame(maxWidth: .infinity, minHeight: 200)
            } else {
                QuietLine("This task is no longer here.").padding(.vertical, Tokens.s6)
            }
        }
        .onAppear { if job == nil { take(desk.book?.job(id)) } }
        .onChange(of: desk.book?.job(id)) { _, new in if job == nil { take(new) } }
        .task(id: id) { await loadDetail() }
        .onDisappear(perform: commit)
        .onChange(of: scenePhase) { _, phase in if phase == .background {
            commit()
            Task { await desk.flush() }
        } }
    }

    private func take(_ found: Job?) {
        guard let found else { return }
        job = found
        draft = Draft(found)
        notesReady = found.projectId == nil || found.notes != nil
    }

    private func loadDetail() async {
        guard let job = desk.book?.job(id), job.projectId != nil else { return }
        do {
            guard let detail = try await app.client?.send(API.item(id)) else { return }
            updates = detail.updates.sorted { $0.createdAt < $1.createdAt }
            if !notesReady {
                self.job?.notes = detail.description
                draft?.notes = detail.description ?? ""
                notesReady = true
            }
        } catch APIError.notFound {
            // Made a moment ago and not sent yet: nothing more to read.
            notesReady = true
        } catch {}
    }

    // MARK: Content

    @ViewBuilder
    private func content(_ job: Job, _ draft: Draft, _ book: Book) -> some View {
        let days = desk.days
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 0) {
                TextField("Title", text: bind(\.title), axis: .vertical)
                    .font(.title2.weight(.semibold))
                    .submitLabel(.done)
                    .onChange(of: draft.title) { _, text in
                        // Return ends the title instead of adding a line.
                        if text.contains("\n") { self.draft?.title = text.replacing("\n", with: ""); typing = false }
                    }
                    .focused($typing)
                    .padding(.vertical, Tokens.s2)
                    .accessibilityIdentifier("job.title")
                Button { self.draft?.important.toggle() } label: {
                    Image(systemName: draft.important ? "star.fill" : "star")
                        .foregroundStyle(draft.important ? Tokens.warning : Tokens.muted)
                        .frame(width: Tokens.target, height: Tokens.target)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Important")
                .accessibilityAddTraits(draft.important ? .isSelected : [])
            }
            .padding(.leading, Tokens.s5).padding(.trailing, Tokens.s2)

            let late = draft.due.map { $0 < days.today } ?? false
            FieldLabel {
                Text("When ·")
                Text(late && job.isOpen ? "\(DeskText.short(draft.due!)), \(DeskText.count(draft.due!.days(until: days.today))) late" : DeskText.when(draft.due, days))
                    .foregroundStyle(late && job.isOpen ? Tokens.warning : Tokens.faint)
            }
            WhenPicker(days: days, due: draft.due) { self.draft?.due = $0 }

            if !candidates(book).isEmpty {
                FieldLabel { Text("Who") }
                HStack(spacing: 6) {
                    ChoiceChip("You", on: draft.owners.contains(book.me), wide: true) { give(book.me, book) }
                    ForEach(candidates(book)) { person in
                        ChoiceChip(person.short, on: draft.owners.contains(person.id), wide: true) { give(person.id, book) }
                    }
                    if draft.project != nil {
                        ChoiceChip("Nobody", on: draft.owners.isEmpty, wide: true) { give(nil, book) }
                    }
                }
                .padding(.horizontal, Tokens.s4)
                .disabled(job.staysPrivate)
                .opacity(job.staysPrivate ? 0.4 : 1)
            }

            if !book.projects.isEmpty {
                FieldLabel {
                    Text("Project ·")
                    Image(systemName: draft.project == nil ? "lock" : "eye").font(.caption2)
                    Text(audience(draft, job, book))
                }
                ProjectPicker(projects: book.projects.filter(\.canWrite), chosen: draft.project, canBePrivate: job.projectId == nil || job.canTakeBack) { choice in
                    self.draft?.move(to: choice, in: book)
                }
                .disabled(job.staysPrivate)
                .opacity(job.staysPrivate ? 0.4 : 1)
            }

            FieldLabel { Text("Notes") }
            TextField(notesReady ? "Add a note" : "Loading the note", text: bind(\.notes), axis: .vertical)
                .lineLimit(1...12)
                .disabled(!notesReady)
                .padding(.horizontal, 14).padding(.vertical, 11)
                .background(Tokens.quiet, in: RoundedRectangle(cornerRadius: Tokens.radiusControl, style: .continuous))
                .padding(.horizontal, Tokens.gutter).padding(.top, Tokens.s1)
                .accessibilityIdentifier("job.notes")

            if draft.project != nil { messages(book) }

            HStack(spacing: Tokens.s1) {
                Button { finish(job) } label: {
                    HStack(spacing: 6) {
                        if job.isOpen { Image(systemName: "checkmark").font(.subheadline.weight(.bold)) }
                        Text(job.isOpen ? "Complete" : "Open again")
                    }
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Tokens.onSignal)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(Tokens.signal, in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("job.finish")
                Button { remove(job) } label: {
                    Image(systemName: "trash").foregroundStyle(Tokens.destructive).frame(width: 48, height: 48).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Delete")
            }
            .padding(.horizontal, Tokens.gutter).padding(.top, Tokens.s4)
        }
        .disabled(!desk.canEdit(job))
    }

    private func bind(_ path: WritableKeyPath<Draft, String>) -> Binding<String> {
        Binding(get: { draft?[keyPath: path] ?? "" }, set: { draft?[keyPath: path] = $0 })
    }

    /// The people who could do it: everyone in its project, or everyone I share a project with.
    private func candidates(_ book: Book) -> [DeskPerson] {
        let members = draft?.project.flatMap { book.project($0)?.memberIds }
        return Array(book.people.filter { p in members?.contains(p.id) ?? (Draft.home(for: p.id, in: book, last: nil) != nil) }.prefix(3))
    }

    private func give(_ person: UUID?, _ book: Book) { draft?.give(to: person, in: book, last: app.prefs.lastProject) }

    private func audience(_ draft: Draft, _ job: Job, _ book: Book) -> String {
        guard let project = draft.project else { return job.staysPrivate ? "Only you see this. It repeats or has steps" : "Only you see this" }
        let others = book.people.filter { book.project(project)?.memberIds.contains($0.id) ?? false }
        let names = others.count == 1 ? others[0].inSentence : others.isEmpty ? "" : "\(others.count) people"
        return others.isEmpty ? "Only you are in this project" : "\(names) can see this"
    }

    // MARK: Messages

    @ViewBuilder
    private func messages(_ book: Book) -> some View {
        FieldLabel { Text("Messages") }
        ForEach(updates) { update in
            let mine = update.author.id == book.me
            let name = mine ? "You" : book.person(update.author.id)?.short ?? update.author.displayName ?? "Someone"
            bubble(update.body, name: name, when: DeskText.ago(desk.days.since(update.createdAt) ?? 0), mine: mine)
        }
        ForEach(Array(desk.unsentMessages(id).enumerated()), id: \.offset) { _, text in
            bubble(text, name: "You", when: "sending", mine: true)
        }
        HStack(spacing: Tokens.s1) {
            TextField(desk.partner.map { "Write to \($0.inSentence)" } ?? "Write a message", text: $message, axis: .vertical)
                .lineLimit(1...5)
                .padding(.horizontal, Tokens.s4).padding(.vertical, 11)
                .background(Tokens.quiet, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .accessibilityIdentifier("job.message")
            Button(action: send) {
                Image(systemName: "arrow.up").font(.body.weight(.semibold))
                    .foregroundStyle(trimmedOrNil(message) == nil ? Tokens.faint : Tokens.signal)
                    .frame(width: Tokens.target, height: Tokens.target).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(trimmedOrNil(message) == nil)
            .accessibilityLabel("Send")
        }
        .padding(.leading, Tokens.gutter).padding(.trailing, Tokens.s2).padding(.top, Tokens.s1)
    }

    private func bubble(_ text: String, name: String, when: String, mine: Bool) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Initial(text: mine ? (app.user?.displayName.prefix(1).uppercased() ?? "I") : name.prefix(1).uppercased(), mine: mine)
            VStack(alignment: .leading, spacing: 1) {
                Text(text).natural().font(.subheadline).foregroundStyle(Tokens.foreground).textSelection(.enabled)
                Text("\u{2068}\(name)\u{2069}, \(when)").font(.footnote).foregroundStyle(Tokens.faint)
            }
            Spacer(minLength: 0)
        }
        .gutter().padding(.vertical, Tokens.s2)
        .accessibilityElement(children: .combine)
    }

    private func send() {
        guard let text = trimmedOrNil(message) else { return }
        // The task as it is on the screen goes first, so the message has a place to land.
        save(label: nil)
        desk.act(nil, [.message(item: id, body: String(text.prefix(10_000)))])
        message = ""
    }

    // MARK: Saving

    /// The sheet closed: one action with everything that changed.
    private func commit() {
        guard !ended else { return }
        save(label: summary)
    }

    private func save(label: String?, then extra: (UUID) -> [Edit] = { _ in [] }) {
        guard let job, let draft, let book = desk.book, book.job(id) != nil else { return }
        let (edits, next) = draft.edits(from: job, me: book.me)
        let all = edits + extra(next)
        guard !all.isEmpty else { return }
        if let project = draft.project { app.prefs.lastProject = project }
        withAnimation(Tokens.glide) { desk.act(label, all) }
        id = next
        self.job = desk.book?.job(next)
        if let now = self.job {
            let notes = draft.notes
            self.draft = Draft(now)
            self.draft?.notes = notes
            self.job?.notes = notes
        }
    }

    /// What the bar says. Words, notes and the star are saved without it.
    private var summary: String? {
        guard let job, let draft, let book = desk.book else { return nil }
        if Set(draft.owners) != Set(job.owners) {
            if draft.owners.isEmpty { return "Nobody has it" }
            if draft.owners.contains(book.me) { return draft.project == nil && job.projectId != nil ? "Private now" : "Yours now" }
            return book.person(draft.owners.first).map { "Handed to \($0.inSentence)" } ?? "Handed over"
        }
        if draft.due != job.due { return draft.due.map { "Moved to \(DeskText.when($0, desk.days, inSentence: true))" } ?? "Date removed" }
        if draft.project != job.projectId { return draft.project.flatMap { book.project($0) }.map { "In \($0.name)" } ?? "Private now" }
        return nil
    }

    private func finish(_ job: Job) {
        let open = job.isOpen, shared = draft?.project != nil
        ended = true
        save(label: open ? "Done" : "Open again") { id in
            open ? [shared ? .completeItem(id) : .completeTask(id)] : [shared ? .reopenItem(id, status: job.statusId) : .reopenTask(id)]
        }
        dismiss()
    }

    private func remove(_ job: Job) {
        ended = true
        withAnimation(Tokens.glide) { desk.act("Deleted", [job.projectId == nil ? .deleteTask(job.id) : .deleteItem(job.id)]) }
        dismiss()
    }
}
