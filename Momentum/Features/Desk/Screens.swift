import MomentumKit
import SwiftUI

/// The frame of a tab: its header stays, its lists scroll, the bar at the bottom covers nothing.
struct DeskPage<Header: View, Content: View>: View {
    @Environment(AppModel.self) private var app
    let tab: AppTab
    @ViewBuilder let header: Header
    @ViewBuilder let content: (Book) -> Content
    @State private var position = ScrollPosition(edge: .top)

    var body: some View {
        let desk = app.desk
        ScrollView {
            LazyVStack(spacing: 0) {
                if let error = desk.error {
                    ErrorLine(error: error) { Task { await desk.refresh() } }.gutter()
                    if desk.outbox.unsent > 0 {
                        QuietLine(desk.outbox.unsent == 1 ? "1 change is kept here until then." : "\(desk.outbox.unsent) changes are kept here until then.")
                    }
                }
                if let book = desk.book {
                    content(book)
                } else if desk.error == nil {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 160).accessibilityLabel("Loading")
                }
            }
            .padding(.bottom, Tokens.s6)
            .animation(Tokens.glide, value: desk.book?.jobs.map(\.id))
        }
        .scrollPosition($position)
        .safeAreaInset(edge: .top, spacing: 0) { header }
        .background(Tokens.background.ignoresSafeArea())
        .refreshable { await desk.refresh() }
        .onChange(of: app.scrollToTop) { _, target in
            if target?.tab == tab { withAnimation(Tokens.glide) { position.scrollTo(edge: .top) } }
        }
    }
}

// MARK: - Today

struct TodayScreen: View {
    @Environment(AppModel.self) private var app
    @AppStorage("desk.undated") private var showUndated = true
    @AppStorage("desk.later") private var showLater = false

    var body: some View {
        let desk = app.desk, days = desk.days
        DeskPage(tab: .today) {
            DeskHeader(title: "Today", detail: days.today.start(in: .current).formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))) {
                ForEach(habits(desk.book)) { HabitCircle(habit: $0) }
                RoundIcon(symbol: "magnifyingglass", label: "Search and settings") { app.sheet = .search }
            }
        } content: { book in
            let now = book.now(days), late = book.overdue(days), owed = book.owedToMe
            let undated = book.undated(days), later = book.later(days)
            let questions = book.questions(later: desk.later)
            let open: (Job) -> Void = { app.sheet = .job($0.id) }

            if app.focus.phase.isLive { FocusBanner().padding(.horizontal, Tokens.gutter).padding(.bottom, Tokens.s2) }
            if let first = questions.first {
                QuestionCard(question: first, count: questions.count).id(first.id).transition(.opacity)
            }
            JobList(jobs: now, place: .now, open: open)
            if !late.isEmpty {
                ListHeader(title: "Overdue", count: late.count) {
                    Button("Clear") { app.sheet = .triage }.buttonStyle(SmallPill()).accessibilityIdentifier("overdue.clear")
                }
                JobList(jobs: late, place: .overdue, open: open)
            }
            if now.isEmpty, late.isEmpty { QuietLine("Nothing is due.").padding(.top, Tokens.s1) }
            if !owed.isEmpty {
                ListHeader(book.people.count == 1 ? "\(book.people[0].inSentence) owes you" : "Owed to you", owed.count)
                JobList(jobs: owed, canAsk: true, open: open)
            }
            if !undated.isEmpty {
                FoldHeader(title: "No date", count: undated.count, open: $showUndated)
                if showUndated { JobList(jobs: undated, open: open) }
            }
            if !later.isEmpty {
                FoldHeader(title: "Later", count: later.count, open: $showLater)
                if showLater { JobList(jobs: later, open: open) }
            }
        }
    }

    /// Up to three fit next to the title; the rest are in Habits.
    private func habits(_ book: Book?) -> [Habit] {
        Array((book?.habits ?? []).filter { $0.archivedAt == nil && $0.countsTowardToday }.prefix(3))
    }
}

/// A habit next to the title: one tap says it is done today.
struct HabitCircle: View {
    @Environment(AppModel.self) private var app
    let habit: Habit

    var body: some View {
        let done = habit.isDoneToday
        Button { withAnimation(Tokens.quick) { app.desk.toggle(habit) } } label: {
            Group {
                if let symbol { Image(systemName: symbol).font(.system(size: 14, weight: .medium)) } else {
                    Text(habit.name.prefix(1)).font(.system(size: 14, weight: .semibold))
                }
            }
            .foregroundStyle(done ? Tokens.success : Tokens.muted)
            .frame(width: 36, height: 36)
            .overlay { Circle().strokeBorder(done ? Tokens.success : Tokens.pressed, lineWidth: 2) }
            .frame(width: Tokens.target, height: Tokens.target)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(habit.name)
        .accessibilityValue(done ? "Done today" : "Not done today")
    }

    /// A picture for the usual habits, by a word in the name; otherwise its first letter.
    private var symbol: String? {
        let name = habit.name.lowercased()
        let pictures: [(String, [String])] = [
            ("dumbbell", ["train", "gym", "workout", "אימון", "כושר"]), ("figure.run", ["run", "walk", "ריצה", "הליכה"]),
            ("book", ["read", "book", "קריאה", "לקרוא", "ספר"]), ("play.rectangle", ["video", "סרטון"]),
            ("drop", ["water", "מים"]), ("moon", ["sleep", "שינה", "לישון"]), ("brain", ["meditat", "מדיטציה"]), ("pencil", ["write", "כתיבה", "לכתוב"]),
        ]
        return pictures.first { $0.1.contains { name.contains($0) } }?.0
    }
}

/// Something only I can answer: approve it, return it with a note, or look at the next one.
struct QuestionCard: View {
    @Environment(AppModel.self) private var app
    let question: Question
    let count: Int
    @State private var returning = false
    @State private var note = ""
    @State private var reason: String?
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(origin).font(.footnote).foregroundStyle(Tokens.faint).lineLimit(1)
            Button(action: open) {
                Text(title).natural().font(.title3.weight(.semibold)).foregroundStyle(Tokens.foreground).multilineTextAlignment(.leading)
            }
            .buttonStyle(.plain)
            .padding(.top, 2).padding(.bottom, 6)
            if let text = trimmedOrNil(reasonText) { Text(text).natural().font(.subheadline).foregroundStyle(Tokens.muted).lineLimit(6) }
            if returning {
                HStack(spacing: Tokens.s1) {
                    TextField("What should change?", text: $note, axis: .vertical)
                        .lineLimit(1...4).focused($focused)
                        .padding(.horizontal, Tokens.s4).padding(.vertical, 11)
                        .background(Tokens.quiet, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                        .accessibilityIdentifier("question.note")
                    Button("Send") {
                        if let text = trimmedOrNil(note) { withAnimation(Tokens.glide) { app.desk.answer(question, note: String(text.prefix(2000))) } }
                    }
                    .buttonStyle(SmallPill(prominent: true))
                    .disabled(trimmedOrNil(note) == nil)
                }
                .padding(.top, Tokens.s3)
            } else {
                HStack(spacing: Tokens.s2) {
                    Button { withAnimation(Tokens.glide) { app.desk.answer(question, note: nil) } } label: { Text("Approve").frame(maxWidth: .infinity) }
                        .buttonStyle(SmallPill(prominent: true)).accessibilityIdentifier("question.approve")
                    Button { withAnimation(Tokens.glide) { returning = true }; focused = true } label: { Text("Return").frame(maxWidth: .infinity) }
                        .buttonStyle(SmallPill()).accessibilityIdentifier("question.return")
                    if count > 1 {
                        Button { withAnimation(Tokens.glide) { app.desk.postpone(question) } } label: { Text("Later").frame(maxWidth: .infinity) }
                            .buttonStyle(SmallPill())
                    }
                }
                .padding(.top, Tokens.s2)
            }
        }
        .padding(.horizontal, Tokens.s5).padding(.top, 18).padding(.bottom, 14)
        .background(Tokens.raised, in: RoundedRectangle(cornerRadius: Tokens.radiusPanel, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: Tokens.radiusPanel, style: .continuous).strokeBorder(Tokens.border) }
        .padding(.horizontal, Tokens.gutter).padding(.vertical, Tokens.s2)
        .task(id: question.id) {
            // Why it was asked: the last message on the item. The card works without it.
            guard case .item(let job) = question, let detail = try? await app.client?.send(API.item(job.id)) else { return }
            reason = detail.updates.max { $0.createdAt < $1.createdAt }?.body ?? detail.description
        }
    }

    private var title: String {
        switch question {
        case .request(let r): r.question
        case .item(let job): job.title
        }
    }

    private var origin: String {
        let book = app.desk.book
        let parts: [String?] = switch question {
        case .request(let r): [r.askedBy.tokenName ?? book?.person(r.askedBy.id)?.inSentence ?? r.askedBy.displayName, r.boardName]
        case .item(let job): [book?.person(job.createdBy)?.inSentence, book?.project(job.projectId)?.name]
        }
        return parts.compactMap { $0 }.joined(separator: ", ") + (count > 1 ? " · 1 of \(count)" : "")
    }

    private var reasonText: String? {
        switch question {
        case .request(let r):
            [r.reason, r.ifYes.isEmpty ? "" : "If yes: \(r.ifYes)", r.ifNo.isEmpty ? "" : "If no: \(r.ifNo)"].filter { !$0.isEmpty }.joined(separator: "\n")
        case .item: reason
        }
    }

    private func open() {
        switch question {
        case .request(let r): app.sheet = .job(r.itemId)
        case .item(let job): app.sheet = .job(job.id)
        }
    }
}

// MARK: - The person I work with

struct PersonScreen: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let desk = app.desk, days = desk.days
        if let person = desk.partner {
            let page = desk.book?.page(of: person.id, days)
            DeskPage(tab: .person) {
                DeskHeader(title: person.short, detail: page.map { "\($0.open) open" }) {
                    if let people = desk.book?.people, people.count > 1 {
                        Menu {
                            ForEach(people) { p in Button(p.name) { desk.choosePartner(p.id) } }
                        } label: {
                            Image(systemName: "chevron.up.chevron.down").font(.footnote.weight(.semibold)).foregroundStyle(Tokens.muted)
                                .frame(width: Tokens.target, height: Tokens.target)
                        }
                        .accessibilityLabel("Another person")
                    }
                    Button("Hand over") { app.sheet = .give }.buttonStyle(SmallPill()).accessibilityIdentifier("person.give")
                }
            } content: { _ in
                let open: (Job) -> Void = { app.sheet = .job($0.id) }
                if let page {
                    ListHeader("Working on", page.working.count)
                    if page.working.isEmpty { QuietLine("Nothing started.") }
                    JobList(jobs: page.working, showsProgress: false, canAsk: true, open: open)
                    if !page.notStarted.isEmpty {
                        ListHeader("Not started", page.notStarted.count)
                        JobList(jobs: page.notStarted, canAsk: true, open: open)
                    }
                    if !page.iOwe.isEmpty {
                        ListHeader("Waiting for you", page.iOwe.count)
                        JobList(jobs: page.iOwe, open: open)
                    }
                    if !page.done.isEmpty {
                        ListHeader("Done this week", page.done.count)
                        JobList(jobs: page.done, open: open)
                    }
                }
            }
        }
    }
}

// MARK: - Projects

struct ProjectsScreen: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var app = app
        let desk = app.desk, days = desk.days
        NavigationStack(path: $app.projectPath) {
            DeskPage(tab: .projects) {
                DeskHeader(title: "Projects") {
                    RoundIcon(symbol: "magnifyingglass", label: "Search and settings") { app.sheet = .search }
                }
            } content: { book in
                let rows = book.projectRows(days)
                if rows.isEmpty { QuietLine("No shared projects yet.") }
                ForEach(rows) { row in
                    NavigationLink(value: row.project.id) { ProjectRowView(row: row, book: book) }.buttonStyle(.plain)
                }
            }
            .toolbarVisibility(.hidden, for: .navigationBar)
            .navigationDestination(for: UUID.self) { ProjectScreen(id: $0) }
        }
    }
}

private struct ProjectRowView: View {
    let row: Book.ProjectRow
    let book: Book

    var body: some View {
        HStack(spacing: Tokens.s3) {
            VStack(alignment: .leading, spacing: 2) {
                Text(row.project.name).font(.body.weight(.semibold)).foregroundStyle(Tokens.foreground)
                Text(first).font(.footnote).foregroundStyle(Tokens.faint)
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(row.late > 0 ? "\(row.late) late" : "\(row.open) open").font(.footnote).monospacedDigit()
                .foregroundStyle(row.late > 0 ? Tokens.warning : Tokens.faint)
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Tokens.faint).accessibilityHidden(true)
        }
        .gutter()
        .frame(minHeight: 68)
        .contentShape(Rectangle())
        .overlay(alignment: .bottom) { Rectangle().fill(Tokens.border).frame(height: 0.5).padding(.leading, Tokens.s5) }
        .accessibilityElement(children: .combine)
    }

    private var first: String {
        guard let job = row.first else { return "Nothing open" }
        let who = job.owners.contains(book.me) ? "You: " : job.owners.compactMap { book.person($0) }.first.map { "\($0.inSentence): " } ?? ""
        return "\(who)\u{2068}\(job.title)\u{2069}"
    }
}

struct ProjectScreen: View {
    @Environment(AppModel.self) private var app
    let id: UUID
    @State private var showDone = false

    var body: some View {
        let project = app.desk.book?.project(id)
        let page = app.desk.book?.page(ofProject: id)
        DeskPage(tab: .projects) {
            // The bar above has the title. An empty view here would take the whole height and push the list off the screen.
            Color.clear.frame(height: 0)
        } content: { _ in
            let open: (Job) -> Void = { app.sheet = .job($0.id) }
            if let page {
                if !page.mine.isEmpty {
                    ListHeader("You", page.mine.count)
                    JobList(jobs: page.mine, showsProject: false, open: open)
                }
                ForEach(page.others, id: \.person.id) { group in
                    ListHeader(group.person.short, group.jobs.count)
                    JobList(jobs: group.jobs, showsProject: false, canAsk: true, open: open)
                }
                if !page.nobody.isEmpty {
                    ListHeader("Nobody yet", page.nobody.count)
                    JobList(jobs: page.nobody, showsProject: false, open: open)
                }
                if page.open == 0 { QuietLine("Nothing open.") }
                if !page.done.isEmpty {
                    FoldHeader(title: "Done", count: page.done.count, open: $showDone)
                    if showDone { JobList(jobs: page.done, showsProject: false, open: open) }
                }
            }
        }
        .navigationTitle(project?.name ?? "Project")
        .navigationSubtitle(page.map { "\($0.open) open" } ?? "")
        .navigationBarTitleDisplayMode(.inline)
    }
}
