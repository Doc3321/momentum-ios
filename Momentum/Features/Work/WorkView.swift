import MomentumKit
import SwiftUI

struct WorkHome: LoadableContent {
    var assigned: [MyWorkItem]
    /// nil when the server has no `/api/work/waiting` yet (decisions are hidden).
    var waiting: WaitingLists?
    var workspaces: [WorkspaceSummary]
    /// nil when the private office can't be read; the section is hidden.
    var ventures: [Venture]?
    /// Work is never "empty": its headline says so itself.
    var isEmptyContent: Bool { false }
}

/// Work: decisions first, then who is working on what, then each venture's next step.
struct WorkView: View {
    @Environment(AppModel.self) private var app
    @State private var loader: Loader<WorkHome>?

    var body: some View {
        NavigationStack {
            List {
                if let loader {
                    LoadView(state: loader.state, emptyMessage: "", retry: { Task { await loader.load() } }) { home in
                        content(home)
                    }
                    .canvasRow()
                }
            }
            .listStyle(.plain)
            .canvas()
            .navigationTitle("Work")
            .toolbar(removing: .title)
            .toolbarTitleDisplayMode(.inline)
            .scrollDismissesKeyboard(.interactively)
            .refreshable { await loader?.load() }
            .navigationDestination(for: WorkRoute.self) { $0.view }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { AnswerBar(queue: app.answers) }
        .task(id: app.dataVersion) {
            if loader == nil { loader = makeLoader() }
            await loader?.load()
            if case .loaded(let home) = loader?.state { app.answers.received(home.waiting?.waitingOnMe) }
        }
    }

    @ViewBuilder
    private func content(_ home: WorkHome) -> some View {
        if let waiting = home.waiting {
            decisions(app.answers.open(waiting.waitingOnMe))
        } else {
            ScreenTitle(lead: "Work.")
        }
        if let waiting = home.waiting, !waiting.iAmWaitingOn.isEmpty {
            GroupTitle(lead: "In progress.", rest: "With other people.")
            ForEach(waiting.iAmWaitingOn) { item in
                NavigationLink(value: WorkRoute.item(item.id)) { ProgressRow(item: item) }
            }
        }
        if !home.assigned.isEmpty {
            GroupTitle(lead: "Yours.")
            ForEach(home.assigned) { item in
                NavigationLink(value: WorkRoute.item(item.id)) { MyWorkRow(item: item, today: app.today) }
            }
        }
        if app.sharedOnly != true, let ventures = home.ventures?.filter({ $0.status != .done }), !ventures.isEmpty {
            GroupTitle(lead: "Ventures.", rest: "And the next step in each.")
            ForEach(ventures) { venture in
                NavigationLink(value: WorkRoute.venture(venture)) { VentureRow(venture: venture) }
            }
        }
        // In the shared-work view the boards are already in the sidebar.
        if app.sharedOnly != true, !home.workspaces.isEmpty {
            GroupTitle(lead: "Shared boards.")
            ForEach(home.workspaces) { ws in
                NavigationLink(value: WorkRoute.workspace(ws)) {
                    HStack {
                        Text(ws.name).font(.mBody).foregroundStyle(Tokens.foreground)
                        Spacer()
                        Text(ws.boardCount == 1 ? "1 board" : "\(ws.boardCount) boards").font(.mMeta).monospacedDigit().foregroundStyle(Tokens.muted)
                    }
                    .frame(minHeight: 56)
                }
            }
        }
    }

    @ViewBuilder
    private func decisions(_ open: [WaitingItem]) -> some View {
        if let first = open.first {
            ScreenTitle(lead: open.count == 1 ? "One decision." : "\(open.count) decisions.", rest: "Waiting for you.")
            DecisionCard(item: first, position: 1, total: open.count)
                .id(first.id)
                .listRowInsets(EdgeInsets(top: 0, leading: Tokens.s4, bottom: 0, trailing: Tokens.s4))
                .listRowSeparator(.hidden)
        } else {
            ScreenTitle(lead: "No decisions.", rest: "Carry on with your day.")
            Text("When someone needs an answer from you, it shows up here.")
                .font(.mBody).foregroundStyle(Tokens.muted)
                .listRowSeparator(.hidden)
        }
    }

    private func makeLoader() -> Loader<WorkHome> {
        Loader { [app] () async throws(APIError) -> WorkHome in
            guard let client = app.client else { throw .unauthorized }
            async let mine = client.result(API.myWork())
            async let waiting = client.result(API.waiting())
            async let spaces = client.result(API.workspaces())
            async let portfolio = client.result(API.portfolio())
            let assigned = try await mine.get().assigned
            let workspaces = try await spaces.get()
            // Only a 404 (older server) hides decisions. Any other failure is shown:
            // "No decisions" must never be a guess.
            let lists: WaitingLists?
            switch await waiting {
            case .success(let value): lists = value
            case .failure(.notFound): lists = nil
            case .failure(let error): throw error
            }
            let ventures = try? await portfolio.get()
            return WorkHome(assigned: assigned, waiting: lists, workspaces: workspaces, ventures: ventures)
        }
    }
}

/// Who has it, what it is, and for how long.
struct ProgressRow: View {
    let item: WaitingItem

    /// Quiet for more than three days.
    private var quiet: Bool { item.waitingSince.map { Date().timeIntervalSince($0) > 3 * 86_400 } ?? false }

    var body: some View {
        HStack(spacing: Tokens.s3) {
            Text(String((item.waitingOnName ?? "?").prefix(1)).uppercased())
                .font(.mMeta.weight(.semibold))
                .foregroundStyle(Tokens.foreground)
                .frame(width: 36, height: 36)
                .background(Tokens.quiet, in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name).font(.mBody).foregroundStyle(Tokens.foreground)
                Text([item.waitingOnName, item.boardName].compactMap { $0 }.joined(separator: ", ")).font(.mMeta).foregroundStyle(Tokens.muted)
                if let since = item.waitingSince {
                    Text("Waiting, asked \(since.formatted(.relative(presentation: .named)))")
                        .font(.mMeta).foregroundStyle(quiet ? Tokens.warning : Tokens.faint)
                }
            }
        }
        .padding(.vertical, Tokens.s3)
        .accessibilityElement(children: .combine)
    }
}

struct VentureRow: View {
    let venture: Venture

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline) {
                Text(venture.name).font(.mBody.weight(.semibold)).foregroundStyle(Tokens.foreground)
                Spacer()
                if venture.overdueTasks > 0 {
                    Text("\(venture.overdueTasks) overdue").font(.mMeta).monospacedDigit().foregroundStyle(Tokens.warning)
                } else if venture.openTasks > 0 {
                    Text("\(venture.openTasks) open").font(.mMeta).monospacedDigit().foregroundStyle(Tokens.faint)
                }
            }
            Text(trimmedOrNil(venture.nextStep) ?? "No next step yet")
                .font(.mBodySmall)
                .foregroundStyle(trimmedOrNil(venture.nextStep) == nil ? Tokens.faint : Tokens.muted)
                .lineLimit(2)
        }
        .padding(.vertical, Tokens.s3)
        .accessibilityElement(children: .combine)
    }
}

/// A venture: its next step, then its open tasks.
struct VentureView: View {
    @Environment(AppModel.self) private var app
    @State var venture: Venture
    @State private var loader: Loader<[TaskItem]>?
    @State private var editing = false
    @State private var writeError: APIError?

    var body: some View {
        List {
            Group {
                ScreenTitle(lead: venture.name + ".")
                Button { editing = true } label: {
                    VStack(alignment: .leading, spacing: Tokens.s1) {
                        Text("Next step").font(.mMeta).foregroundStyle(Tokens.faint)
                        Text(trimmedOrNil(venture.nextStep) ?? "Choose one").font(.mTitle).foregroundStyle(Tokens.foreground)
                            .multilineTextAlignment(.leading)
                    }
                    .padding(Tokens.s6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Tokens.raised, in: RoundedRectangle(cornerRadius: Tokens.radiusPanel, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityHint("Edit the next step and status")
                .listRowSeparator(.hidden)
                GroupTitle(lead: "Tasks.")
                if let writeError { ErrorLine(error: writeError) { self.writeError = nil } }
                if let loader {
                    LoadView(state: loader.state, emptyMessage: "No open tasks here.", retry: { Task { await loader.load() } }) { tasks in
                        ForEach(tasks) { task in
                            TaskRow(task: task, today: app.today) { Task { await complete(task) } }
                        }
                    }
                }
            }
            .canvasRow()
        }
        .listStyle(.plain)
        .canvas()
        .navigationTitle(venture.name)
        .toolbar(removing: .title)
        .toolbarTitleDisplayMode(.inline)
        .refreshable { await loader?.load() }
        .task(id: app.dataVersion) {
            if loader == nil {
                let id = venture.projectId
                loader = app.loader { API.tasks(project: id) }
            }
            await loader?.load()
        }
        .sheet(isPresented: $editing) {
            VentureEditor(venture: venture) { updated in
                venture = updated
                app.didChangeData()
            }
            .presentationDetents([.medium])
        }
    }

    private func complete(_ task: TaskItem) async {
        guard task.status == .open else { return }
        loader?.mutate { $0.removeAll { $0.id == task.id } }
        switch await app.send(API.completeTask(task.id)) {
        case .success:
            writeError = nil
            app.didChangeData()
        case .failure(let error):
            if error != .unauthorized { writeError = error }
            await loader?.load()
        }
    }
}

struct MyWorkRow: View {
    let item: MyWorkItem
    let today: LocalDate

    var body: some View {
        HStack(spacing: Tokens.s3) {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name).font(.mBody).foregroundStyle(Tokens.foreground)
                Text([item.boardName, item.statusLabel].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", "))
                    .font(.mMeta).foregroundStyle(Tokens.muted)
            }
            Spacer()
            if let due = item.dueDate {
                Text(DateText.relative(due, today: today)).font(.mMeta).monospacedDigit()
                    .foregroundStyle(due < today ? Tokens.warning : Tokens.faint)
            }
        }
        .frame(minHeight: 60)
        .accessibilityElement(children: .combine)
    }
}

/// Navigation inside the Work tab.
enum WorkRoute: Hashable {
    case workspace(WorkspaceSummary)
    case venture(Venture)
    case board(UUID)
    case item(UUID)
    case notes(WorkspaceSummary)
    case note(UUID)
    case decisions(WorkspaceSummary)

    @MainActor @ViewBuilder
    var view: some View {
        switch self {
        case .workspace(let ws): WorkspaceView(workspace: ws)
        case .venture(let venture): VentureView(venture: venture)
        case .board(let id): BoardView(boardId: id)
        case .item(let id): ItemDetailView(itemId: id)
        case .notes(let ws): NotesView(workspace: ws)
        case .note(let id): NoteDetailView(noteId: id)
        case .decisions(let ws): WorkDecisionsView(workspace: ws)
        }
    }
}
