import MomentumKit
import SwiftUI

struct WorkHome: LoadableContent {
    var assigned: [MyWorkItem]
    /// nil when the server has no `/api/work/waiting` yet (the lists are hidden).
    var waiting: WaitingLists?
    var workspaces: [WorkspaceSummary]
    var isEmptyContent: Bool { assigned.isEmpty && workspaces.isEmpty && (waiting.map { $0.waitingOnMe.isEmpty && $0.iAmWaitingOn.isEmpty } ?? true) }
}

/// Work: act on what concerns me in shared work.
struct WorkView: View {
    @Environment(AppModel.self) private var app
    @State private var loader: Loader<WorkHome>?
    @State private var list: Mine = .assigned

    enum Mine: String, CaseIterable { case assigned = "Assigned", waitingOnMe = "Waiting on me", iAmWaitingOn = "I'm waiting on" }

    var body: some View {
        NavigationStack {
            List {
                if let loader {
                    LoadView(state: loader.state, emptyMessage: "No shared work yet. Workspaces you join on the web appear here.",
                             retry: { Task { await loader.load() } }) { home in
                        myWork(home)
                        if !home.workspaces.isEmpty {
                            Section {
                                ForEach(home.workspaces) { ws in
                                    NavigationLink(value: WorkRoute.workspace(ws)) {
                                        HStack(spacing: Tokens.s3) {
                                            RoundedRectangle(cornerRadius: 3).fill(Tokens.color(hex: ws.color)).frame(width: 10, height: 10)
                                            Text(ws.name).font(.mBody)
                                            Spacer()
                                            Text("\(ws.boardCount) boards").font(.mMeta).monospacedDigit().foregroundStyle(Tokens.muted)
                                        }
                                        .frame(minHeight: 48)
                                    }
                                    .listRowBackground(Color.clear)
                                }
                            } header: { SectionLabel(title: "Workspaces", count: home.workspaces.count) }
                        }
                    }
                    .canvasRow()
                }
            }
            .listStyle(.plain)
            .canvas()
            .navigationTitle("Work")
            .refreshable { await loader?.load() }
            .navigationDestination(for: WorkRoute.self) { $0.view }
        }
        .task(id: app.dataVersion) {
            if loader == nil { loader = makeLoader() }
            await loader?.load()
        }
    }

    @ViewBuilder
    private func myWork(_ home: WorkHome) -> some View {
        Section {
            if home.waiting != nil {
                Picker("My work", selection: $list) {
                    ForEach(Mine.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
            }
            switch (list, home.waiting) {
            case (.assigned, _), (_, nil):
                if home.assigned.isEmpty {
                    Text("Nothing assigned to you.").font(.mBody).foregroundStyle(Tokens.muted).listRowBackground(Color.clear)
                }
                ForEach(home.assigned) { item in
                    NavigationLink(value: WorkRoute.item(item.id)) { MyWorkRow(item: item, today: app.today) }
                        .listRowBackground(Color.clear)
                }
            case (.waitingOnMe, let waiting?):
                waitingRows(waiting.waitingOnMe, empty: "Nobody is waiting on you.", showWho: false)
            case (.iAmWaitingOn, let waiting?):
                waitingRows(waiting.iAmWaitingOn, empty: "You aren't waiting on anyone.", showWho: true)
            }
        } header: {
            SectionLabel(title: "My work")
        }
    }

    @ViewBuilder
    private func waitingRows(_ items: [WaitingItem], empty: String, showWho: Bool) -> some View {
        if items.isEmpty {
            Text(empty).font(.mBody).foregroundStyle(Tokens.muted).listRowBackground(Color.clear)
        }
        ForEach(items) { item in
            NavigationLink(value: WorkRoute.item(item.id)) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.name).font(.mBody)
                    Text(waitingMeta(item, showWho: showWho)).font(.mMeta).monospacedDigit().foregroundStyle(Tokens.muted)
                }
                .frame(minHeight: 52, alignment: .leading)
            }
            .listRowBackground(Color.clear)
        }
    }

    private func waitingMeta(_ item: WaitingItem, showWho: Bool) -> String {
        var parts = [item.boardName]
        if showWho, let who = item.waitingOnName { parts.append("on \(who)") }
        if let since = item.waitingSince { parts.append("since \(since.formatted(.relative(presentation: .named)))") }
        if let due = item.dueDate { parts.append("due \(DateText.relative(due, today: app.today).lowercased())") }
        return parts.joined(separator: " · ")
    }

    private func makeLoader() -> Loader<WorkHome> {
        Loader { [app] () async throws(APIError) -> WorkHome in
            guard let client = app.client else { throw .unauthorized }
            async let mine = client.result(API.myWork())
            async let waiting = client.result(API.waiting())
            async let spaces = client.result(API.workspaces())
            let assigned = try await mine.get().assigned
            let workspaces = try await spaces.get()
            // 404 (older server) hides the waiting lists; other failures do too, without blocking My Work.
            let lists = try? await waiting.get()
            return WorkHome(assigned: assigned, waiting: lists, workspaces: workspaces)
        }
    }
}

struct MyWorkRow: View {
    let item: MyWorkItem
    let today: LocalDate

    var body: some View {
        HStack(spacing: Tokens.s3) {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name).font(.mBody)
                Text([item.workspaceName, item.boardName].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.mMeta).foregroundStyle(Tokens.muted)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 4) {
                if let label = item.statusLabel { StatusPill(label: label, hex: item.statusColor) }
                if let due = item.dueDate {
                    Text(DateText.relative(due, today: today)).font(.mCaption).monospacedDigit()
                        .foregroundStyle(due < today ? Tokens.destructive : Tokens.muted)
                }
            }
        }
        .frame(minHeight: 52)
    }
}

/// Navigation inside the Work tab.
enum WorkRoute: Hashable {
    case workspace(WorkspaceSummary)
    case board(UUID)
    case item(UUID)
    case notes(WorkspaceSummary)
    case note(UUID)
    case decisions(WorkspaceSummary)

    @MainActor @ViewBuilder
    var view: some View {
        switch self {
        case .workspace(let ws): WorkspaceView(workspace: ws)
        case .board(let id): BoardView(boardId: id)
        case .item(let id): ItemDetailView(itemId: id)
        case .notes(let ws): NotesView(workspace: ws)
        case .note(let id): NoteDetailView(noteId: id)
        case .decisions(let ws): WorkDecisionsView(workspace: ws)
        }
    }
}
