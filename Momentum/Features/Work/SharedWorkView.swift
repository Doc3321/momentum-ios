import MomentumKit
import SwiftUI

/// The whole app for a partner: what waits for them, then every shared board one click away.
/// On the Mac the list is a sidebar; on the iPhone it is the first screen.
struct SharedWorkView: View {
    enum Place: Hashable {
        case forYou
        case board(UUID)
        case notes(WorkspaceSummary)
        case decisions(WorkspaceSummary)
        case settings
    }

    struct Space: Identifiable, Equatable, Sendable {
        var summary: WorkspaceSummary
        var boards: [BoardSummary]
        var id: UUID { summary.id }
    }

    struct Home: LoadableContent {
        var spaces: [Space]
        var isEmptyContent: Bool { spaces.isEmpty }
    }

    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var width
    @State private var place: Place?
    @State private var loader: Loader<Home>?

    var body: some View {
        @Bindable var app = app
        NavigationSplitView {
            sidebar
        } detail: {
            detail
        }
        .sheet(isPresented: $app.showCapture) {
            NewItemSheet(boards: (loader?.value?.spaces ?? []).flatMap { space in
                space.summary.role.canWrite ? space.boards : []
            }, board: app.currentBoard)
            .presentationDetents([.medium, .large])
        }
        .onAppear { if place == nil, width == .regular { place = .forYou } }
        .task(id: app.dataVersion) {
            if loader == nil { loader = makeLoader() }
            await loader?.load()
        }
        // Two people work on the same boards: pick up the other one's changes while the window is open.
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(45))
                if !Task.isCancelled { app.refreshScreens() }
            }
        }
    }

    private var sidebar: some View {
        List(selection: $place) {
            Label("For you", systemImage: "square.stack")
                .badge(app.answers.count ?? 0)
                .tag(Place.forYou)
            if let loader {
                LoadView(state: loader.state, emptyMessage: "No shared boards yet.", retry: { Task { await loader.load() } }) { home in
                    ForEach(home.spaces) { space in
                        Section(space.summary.name) {
                            ForEach(space.boards) { board in
                                HStack(spacing: Tokens.s3) {
                                    Circle().fill(Tokens.color(hex: board.color)).frame(width: 9, height: 9).accessibilityHidden(true)
                                    Text(board.name).lineLimit(1)
                                    Spacer()
                                    Text("\(board.itemCount - board.doneCount)").font(.mMeta).monospacedDigit().foregroundStyle(Tokens.faint)
                                        .accessibilityLabel("\(board.itemCount - board.doneCount) open")
                                }
                                .tag(Place.board(board.id))
                            }
                            Label("Meeting notes", systemImage: "doc.text").tag(Place.notes(space.summary))
                            Label("Decisions", systemImage: "checkmark.seal").tag(Place.decisions(space.summary))
                        }
                    }
                }
            }
            Section { Label("Settings", systemImage: "gearshape").tag(Place.settings) }
        }
        .listStyle(.sidebar)
        .navigationTitle("Momentum")
        .refreshable { await loader?.load() }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { app.showCapture = true } label: { Label("New item", systemImage: "plus") }
                    .accessibilityIdentifier("shared.new")
            }
        }
    }

    @ViewBuilder
    private var detail: some View {
        switch place {
        case .board(let id):
            stack { BoardView(boardId: id) }.id(id)
        case .notes(let space):
            stack { NotesView(workspace: space) }.id(place)
        case .decisions(let space):
            stack { WorkDecisionsView(workspace: space) }.id(place)
        case .settings:
            stack { SettingsView() }
        case .forYou, nil:
            WorkView().macColumn()
        }
    }

    private func stack(@ViewBuilder _ content: () -> some View) -> some View {
        let root = content()
        return NavigationStack {
            root.navigationDestination(for: WorkRoute.self) { $0.view }
        }
        .macColumn()
    }

    private func makeLoader() -> Loader<Home> {
        Loader { [app] () async throws(APIError) -> Home in
            guard let client = app.client else { throw .unauthorized }
            var spaces: [Space] = []
            for summary in try await client.send(API.workspaces()) {
                let boards = try await client.send(API.boards(workspace: summary.id))
                spaces.append(Space(summary: summary, boards: boards.filter { $0.archivedAt == nil }))
            }
            return Home(spaces: spaces)
        }
    }
}

/// Add an item to a shared board: the words, the board, who takes it, and when.
struct NewItemSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let boards: [BoardSummary]
    @State var board: UUID?
    @State private var name = ""
    @State private var itemId = UUID()
    @State private var members: [WorkMember] = []
    @State private var assignee: UUID?
    @State private var hasDue = false
    @State private var due = Date()
    @State private var busy = false
    @State private var error: APIError?
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            Form {
                TextField("What needs doing?", text: $name, axis: .vertical)
                    .font(.mTitleSmall)
                    .focused($focused)
                    .accessibilityIdentifier("item.name")
                    .onSubmit { Task { await save() } }
                Picker("Board", selection: $board) {
                    ForEach(boards) { Text($0.name).tag(UUID?.some($0.id)) }
                }
                Picker("Who", selection: $assignee) {
                    Text("Nobody yet").tag(UUID?.none)
                    ForEach(members) { Text($0.userId == app.user?.id ? "Me" : $0.displayName).tag(UUID?.some($0.userId)) }
                }
                Toggle("Due date", isOn: $hasDue)
                if hasDue { DatePicker("Due", selection: $due, displayedComponents: .date) }
                if let error { ErrorLine(error: error) { Task { await save() } } }
            }
            .scrollContentBackground(.hidden)
            .background(Tokens.elevated)
            .navigationTitle("New item")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") { Task { await save() } }
                        .keyboardShortcut(.return, modifiers: .command)
                        .disabled(!canSave)
                }
            }
        }
        .onAppear {
            if board == nil || !boards.contains(where: { $0.id == board }) { board = boards.first?.id }
            focused = true
        }
        .task(id: board) {
            guard let board, let payload = try? await app.client?.send(API.board(board)) else { return }
            members = payload.members
            if let assignee, !members.contains(where: { $0.userId == assignee }) { self.assignee = nil }
        }
    }

    private var canSave: Bool { trimmedOrNil(name) != nil && board != nil && !busy }

    private func save() async {
        guard canSave, let text = trimmedOrNil(name), let board else { return }
        busy = true
        defer { busy = false }
        let day = hasDue ? LocalDate(due, in: .current) : nil
        switch await app.send(API.createItem(id: itemId, board: board, name: String(text.prefix(300)), assignees: [assignee].compactMap { $0 }, dueDate: day)) {
        case .success:
            app.didChangeData()
            dismiss()
        case .failure(let error):
            // Trying again keeps the same id, so nothing is added twice.
            if error != .unauthorized { self.error = error }
        }
    }
}
