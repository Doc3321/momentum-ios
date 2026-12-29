import MomentumKit
import SwiftUI

/// A workspace: its boards, meeting notes and decisions log.
struct WorkspaceView: View {
    @Environment(AppModel.self) private var app
    let workspace: WorkspaceSummary
    @State private var loader: Loader<[BoardSummary]>?

    var body: some View {
        List {
            Section {
                NavigationLink(value: WorkRoute.notes(workspace)) { Label("Meeting notes", systemImage: "doc.text") }
                NavigationLink(value: WorkRoute.decisions(workspace)) { Label("Decisions", systemImage: "checkmark.seal") }
            }
            .listRowBackground(Color.clear)
            if let loader {
                LoadView(state: loader.state, emptyMessage: "No boards in this workspace yet.", retry: { Task { await loader.load() } }) { boards in
                    Section {
                        ForEach(boards.filter { $0.archivedAt == nil }) { board in
                            NavigationLink(value: WorkRoute.board(board.id)) {
                                HStack(spacing: Tokens.s3) {
                                    RoundedRectangle(cornerRadius: 3).fill(Tokens.color(hex: board.color)).frame(width: 10, height: 10)
                                    Text(board.name).font(.mBody)
                                    Spacer()
                                    Text("\(board.doneCount)/\(board.itemCount)").font(.mMeta).monospacedDigit().foregroundStyle(Tokens.muted)
                                        .accessibilityLabel("\(board.doneCount) of \(board.itemCount) done")
                                }
                                .frame(minHeight: 48)
                            }
                            .listRowBackground(Color.clear)
                        }
                    } header: { SectionLabel(title: "Boards", count: boards.count) }
                }
                .canvasRow()
            }
        }
        .listStyle(.plain)
        .canvas()
        .navigationTitle(workspace.name)
        .refreshable { await loader?.load() }
        .task {
            if loader == nil {
                let id = workspace.id
                loader = app.loader { API.boards(workspace: id) }
            }
            await loader?.load()
        }
    }
}

struct BoardBox: LoadableContent {
    var board: BoardPayload
    var isEmptyContent: Bool { board.items.isEmpty }
}

/// A board's items grouped like the web (top-level items per group).
struct BoardView: View {
    @Environment(AppModel.self) private var app
    let boardId: UUID
    @State private var loader: Loader<BoardBox>?
    @State private var writeError: APIError?

    var body: some View {
        List {
            if let loader {
                LoadView(state: loader.state, emptyMessage: "This board has no items yet.", retry: { Task { await loader.load() } }) { box in
                    ForEach(box.board.sections, id: \.group.id) { section in
                        Section {
                            ForEach(section.items) { item in
                                NavigationLink(value: WorkRoute.item(item.id)) { row(item, box.board) }
                                    .contextMenu { statusMenu(item, box.board) }
                                    .listRowBackground(Color.clear)
                            }
                        } header: {
                            HStack(spacing: Tokens.s2) {
                                Circle().fill(Tokens.color(hex: section.group.color)).frame(width: 8, height: 8)
                                SectionLabel(title: section.group.name, count: section.items.count)
                            }
                        }
                    }
                }
                .canvasRow()
            }
        }
        .listStyle(.plain)
        .canvas()
        .navigationTitle(loader?.value?.board.board.name ?? "Board")
        .refreshable { await loader?.load() }
        .safeAreaInset(edge: .bottom) { if let writeError { ErrorLine(error: writeError) { self.writeError = nil }.padding(Tokens.gutter) } }
        .onAppear { app.currentBoard = boardId }
        .onDisappear { if app.currentBoard == boardId { app.currentBoard = nil } }
        .task(id: app.dataVersion) {
            if loader == nil {
                let id = boardId
                loader = Loader { [app] () async throws(APIError) -> BoardBox in
                    guard let client = app.client else { throw .unauthorized }
                    return BoardBox(board: try await client.send(API.board(id)))
                }
            }
            await loader?.load()
        }
    }

    /// Right click on the Mac, long press on the iPhone: change the status without opening the item.
    @ViewBuilder
    private func statusMenu(_ item: BoardItem, _ board: BoardPayload) -> some View {
        if board.role.canWrite {
            ForEach(board.statuses.sorted { $0.position < $1.position }) { status in
                Button {
                    Task { await setStatus(item, status.id) }
                } label: {
                    if status.id == item.statusId { Label(status.label, systemImage: "checkmark") } else { Text(status.label) }
                }
            }
        }
    }

    private func setStatus(_ item: BoardItem, _ status: UUID) async {
        switch await app.send(API.updateItem(item.id, ["status_id": .uuid(status)])) {
        case .success:
            writeError = nil
            app.didChangeData()
        case .failure(let error):
            if error != .unauthorized { writeError = error }
            await loader?.load()
        }
    }

    private func rowMeta(_ item: BoardItem, names: [String], board: BoardPayload) -> String {
        var parts: [String] = []
        if !names.isEmpty { parts.append(names.joined(separator: ", ")) }
        if let waitingOn = item.waitingOnId, let member = board.members.first(where: { $0.userId == waitingOn }) {
            parts.append("waiting on \(member.displayName)")
        }
        return parts.joined(separator: " · ")
    }

    private func row(_ item: BoardItem, _ board: BoardPayload) -> some View {
        let status = board.statuses.first { $0.id == item.statusId }
        let names = item.assigneeIds.compactMap { id in board.members.first { $0.userId == id }?.displayName }
        return HStack(spacing: Tokens.s3) {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name).font(.mBody).strikethrough(item.completedAt != nil, color: Tokens.faint)
                let meta = rowMeta(item, names: names, board: board)
                if !meta.isEmpty {
                    Text(meta).font(.mMeta).foregroundStyle(Tokens.muted)
                }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 4) {
                if let status { StatusPill(label: status.label, hex: status.color) }
                if let due = item.dueDate {
                    Text(DateText.relative(due, today: app.today)).font(.mCaption).monospacedDigit().foregroundStyle(Tokens.muted)
                }
            }
        }
        .frame(minHeight: 52)
    }
}

struct ItemBox: LoadableContent {
    var item: ItemDetail
    var board: BoardPayload
    var isEmptyContent: Bool { false }
}

/// Item detail: status, assignees, due date, waiting on, updates.
struct ItemDetailView: View {
    @Environment(AppModel.self) private var app
    let itemId: UUID
    @State private var loader: Loader<ItemBox>?
    @State private var comment = ""
    @State private var commentKey = UUID().uuidString
    @State private var writeError: APIError?
    @State private var busy = false

    var body: some View {
        Form {
            if let loader {
                switch loader.state {
                case .loaded(let box), .loading(previous: let box?), .failed(_, previous: let box?):
                    if let error = loader.state.error ?? writeError { ErrorLine(error: error) { Task { await loader.load() } } }
                    content(box)
                case .failed(let error, previous: nil):
                    ErrorLine(error: error) { Task { await loader.load() } }
                case .idle, .loading(previous: nil), .empty:
                    ProgressView()
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Tokens.background)
        .navigationTitle(loader?.value?.item.item.name ?? "Item")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await loader?.load() }
        .task {
            if loader == nil { loader = makeLoader() }
            await loader?.load()
        }
    }

    @ViewBuilder
    private func content(_ box: ItemBox) -> some View {
        let item = box.item.item
        let canWrite = box.board.role.canWrite
        Section {
            Text(item.name).font(.mTitleSmall)
            if let description = trimmedOrNil(box.item.description) {
                Text(description).font(.mBodySmall).foregroundStyle(Tokens.muted)
            }
        }
        Section {
            Picker("Status", selection: Binding(
                get: { item.statusId },
                set: { value in Task { await update(["status_id": .optional(value)]) } }
            )) {
                Text("None").tag(UUID?.none)
                ForEach(box.board.statuses.sorted { $0.position < $1.position }) { Text($0.label).tag(UUID?.some($0.id)) }
            }
            .disabled(!canWrite || busy)

            DueDateRow(due: item.dueDate, timeZone: app.timeZone, enabled: canWrite && !busy) { date in
                Task { await update(["due_date": .optional(date)]) }
            }

            NavigationLink {
                MemberPicker(title: "Assignees", members: box.board.members, selected: Set(item.assigneeIds), multiple: true) { ids in
                    Task { await update(["assignee_ids": .array(ids.map { .uuid($0) })]) }
                }
            } label: {
                LabeledContent("Assignees", value: names(item.assigneeIds, box.board).ifEmpty("Nobody"))
            }
            .disabled(!canWrite)

            NavigationLink {
                MemberPicker(title: "Waiting on", members: box.board.members, selected: Set([item.waitingOnId].compactMap { $0 }), multiple: false) { ids in
                    Task { await update(["waiting_on_id": .optional(ids.first)]) }
                }
            } label: {
                LabeledContent("Waiting on", value: item.waitingOnId.map { names([$0], box.board) }?.ifEmpty("Someone") ?? "Nobody")
            }
            .disabled(!canWrite)
        }

        Section("Updates") {
            if box.item.updates.isEmpty {
                Text("No updates yet.").foregroundStyle(Tokens.muted)
            }
            ForEach(box.item.updates) { update in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(update.author.displayName ?? "Former member").font(.mMeta.weight(.semibold))
                        Spacer()
                        Text(update.createdAt.formatted(.relative(presentation: .named))).font(.mCaption).foregroundStyle(Tokens.faint)
                    }
                    Text(update.body).font(.mBodySmall)
                }
                .padding(.vertical, 2)
            }
            if canWrite {
                HStack(alignment: .bottom) {
                    TextField("Write an update", text: $comment, axis: .vertical).lineLimit(1...5)
                        .onChange(of: comment) { _, _ in commentKey = UUID().uuidString }
                    Button { Task { await post() } } label: { Image(systemName: "arrow.up.circle.fill").font(.title2) }
                        .disabled(trimmedOrNil(comment) == nil || busy)
                        .accessibilityLabel("Post update")
                        .frame(minWidth: Tokens.target, minHeight: Tokens.target)
                }
            }
        }
    }

    private func names(_ ids: [UUID], _ board: BoardPayload) -> String {
        ids.compactMap { id in board.members.first { $0.userId == id }?.displayName }.joined(separator: ", ")
    }

    private func makeLoader() -> Loader<ItemBox> {
        let id = itemId
        return Loader { [app] () async throws(APIError) -> ItemBox in
            guard let client = app.client else { throw .unauthorized }
            let item = try await client.send(API.item(id))
            let board = try await client.send(API.board(item.boardId))
            return ItemBox(item: item, board: board)
        }
    }

    /// Absolute field writes; a 409 or any failure refetches the server's truth.
    private func update(_ fields: [String: JSONValue]) async {
        busy = true
        defer { busy = false }
        switch await app.send(API.updateItem(itemId, fields)) {
        case .success:
            writeError = nil
            app.didChangeData()
        case .failure(let error):
            if error != .unauthorized { writeError = error }
        }
        await loader?.load()
    }

    private func post() async {
        guard let text = trimmedOrNil(comment) else { return }
        busy = true
        defer { busy = false }
        switch await app.send(API.addItemUpdate(itemId, body: String(text.prefix(10_000))), key: commentKey) {
        case .success:
            comment = ""
            commentKey = UUID().uuidString
            writeError = nil
            await loader?.load()
        case .failure(let error):
            if error != .unauthorized { writeError = error }
        }
    }
}

struct DueDateRow: View {
    let due: LocalDate?
    let timeZone: TimeZone
    let enabled: Bool
    let onChange: (LocalDate?) -> Void
    @State private var picking = false
    @State private var date = Date()

    var body: some View {
        HStack {
            Text("Due")
            Spacer()
            if let due {
                Button(due.description) { date = due.start(in: timeZone); picking = true }.monospacedDigit()
                Button { onChange(nil) } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Tokens.faint) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear due date")
            } else {
                Button("Set") { date = Date(); picking = true }
            }
        }
        .disabled(!enabled)
        .sheet(isPresented: $picking) {
            NavigationStack {
                DatePicker("Due", selection: $date, displayedComponents: .date)
                    .datePickerStyle(.graphical)
                    .padding()
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { picking = false } }
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Set") {
                                onChange(LocalDate(date, in: timeZone))
                                picking = false
                            }
                        }
                    }
            }
            .presentationDetents([.medium])
        }
    }
}

struct MemberPicker: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    let members: [WorkMember]
    @State var selected: Set<UUID>
    let multiple: Bool
    let onSave: ([UUID]) -> Void

    var body: some View {
        List {
            ForEach(members) { member in
                Button {
                    if selected.contains(member.userId) {
                        selected.remove(member.userId)
                    } else {
                        if !multiple { selected.removeAll() }
                        selected.insert(member.userId)
                    }
                } label: {
                    HStack {
                        Text(member.displayName).foregroundStyle(Tokens.foreground)
                        Spacer()
                        if selected.contains(member.userId) { Image(systemName: "checkmark").foregroundStyle(Tokens.signal) }
                    }
                    .frame(minHeight: Tokens.target)
                }
                .accessibilityAddTraits(selected.contains(member.userId) ? .isSelected : [])
            }
        }
        .navigationTitle(title)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    onSave(Array(selected))
                    dismiss()
                }
            }
        }
    }
}

extension String {
    func ifEmpty(_ fallback: String) -> String { isEmpty ? fallback : self }
}
