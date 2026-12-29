import Foundation

/// One write to the server. Each is safe to repeat: ids are made here and values are absolute.
public enum Edit: Codable, Equatable, Sendable {
    case addTask(id: UUID, title: String, due: LocalDate?)
    case editTask(id: UUID, Fields)
    case completeTask(UUID)
    case reopenTask(UUID)
    case deleteTask(UUID)

    case addItem(id: UUID, project: UUID, title: String, owners: [UUID], due: LocalDate?)
    case editItem(id: UUID, Fields)
    case completeItem(UUID)
    case reopenItem(UUID, status: UUID?)
    case deleteItem(UUID)
    case message(item: UUID, body: String)

    /// A private task becomes an item others see.
    case share(task: UUID, item: UUID, project: UUID, owners: [UUID])
    /// An item only I touched becomes a private task again.
    case takeBack(item: UUID, task: UUID)
    case moveItem(id: UUID, project: UUID)

    case answerRequest(id: UUID, note: String?)
    case logHabit(id: UUID, day: LocalDate, count: Int)

    /// The fields that change; nil means unchanged.
    public struct Fields: Codable, Equatable, Sendable {
        public var title: String?
        public var notes: String?
        public var due: Change<LocalDate>?
        public var important: Bool?
        public var owners: [UUID]?
        public var waitingOn: Change<UUID>?

        public init(title: String? = nil, notes: String? = nil, due: Change<LocalDate>? = nil, important: Bool? = nil,
                    owners: [UUID]? = nil, waitingOn: Change<UUID>? = nil) {
            self.title = title
            self.notes = notes
            self.due = due
            self.important = important
            self.owners = owners
            self.waitingOn = waitingOn
        }

        public var isEmpty: Bool { self == Fields() }
    }

    /// A value that can also be cleared.
    public enum Change<Value: Codable & Equatable & Sendable>: Codable, Equatable, Sendable {
        case set(Value)
        case clear

        public init(_ value: Value?) { self = value.map(Change.set) ?? .clear }
        public var value: Value? { if case .set(let v) = self { v } else { nil } }
    }
}

public extension Edit {
    /// The request that carries this edit. Every answer body is ignored: the lists are read again.
    var endpoint: Endpoint<NoContent> {
        func id(_ value: UUID) -> String { value.uuidString.lowercased() }
        switch self {
        case .addTask(let task, let title, let due):
            var body: [String: JSONValue] = ["id": .uuid(task), "title": .string(title)]
            if let due { body["due_date"] = .date(due) }
            return Endpoint(.post, "/tasks", body: .object(body))
        case .editTask(let task, let f):
            return Endpoint(.patch, "/tasks/\(id(task))", body: .object(f.body(title: "title", notes: "notes")))
        case .completeTask(let task): return Endpoint(.post, "/tasks/\(id(task))/complete")
        case .reopenTask(let task): return Endpoint(.post, "/tasks/\(id(task))/reopen")
        case .deleteTask(let task): return Endpoint(.delete, "/tasks/\(id(task))")
        case .addItem(let item, let project, let title, let owners, let due):
            return Endpoint(.post, "/work/boards/\(id(project))/items", body: .object([
                "id": .uuid(item), "name": .string(title), "assignee_ids": .array(owners.map(JSONValue.uuid)), "due_date": .optional(due),
            ]))
        case .editItem(let item, let f):
            return Endpoint(.patch, "/work/items/\(id(item))", body: .object(f.body(title: "name", notes: "description")))
        case .completeItem(let item): return Endpoint(.post, "/work/items/\(id(item))/complete")
        case .reopenItem(let item, let status):
            return Endpoint(.post, "/work/items/\(id(item))/reopen", body: .object(["status_id": .optional(status)]))
        case .deleteItem(let item): return Endpoint(.delete, "/work/items/\(id(item))")
        case .message(let item, let body): return Endpoint(.post, "/work/items/\(id(item))/updates", body: .object(["body": .string(body)]))
        case .share(let task, let item, let project, let owners):
            return Endpoint(.post, "/work/share", body: .object([
                "task_id": .uuid(task), "item_id": .uuid(item), "project_id": .uuid(project), "assignee_ids": .array(owners.map(JSONValue.uuid)),
            ]))
        case .takeBack(let item, let task):
            return Endpoint(.post, "/work/items/\(id(item))/take-back", body: .object(["task_id": .uuid(task)]))
        case .moveItem(let item, let project):
            return Endpoint(.post, "/work/items/\(id(item))/move", body: .object(["project_id": .uuid(project)]))
        case .answerRequest(let request, let note):
            if let note { return Endpoint(.post, "/work/requests/\(id(request))/return", body: .object(["note": .string(note)])) }
            return Endpoint(.post, "/work/requests/\(id(request))/approve")
        case .logHabit(let habit, let day, let count):
            if count == 0 { return Endpoint(.delete, "/habits/\(id(habit))/logs/\(day)") }
            return Endpoint(.put, "/habits/\(id(habit))/logs/\(day)", body: .object(["count": .int(count), "skipped": .bool(false)]))
        }
    }
}

private extension Edit.Fields {
    func body(title titleKey: String, notes notesKey: String) -> [String: JSONValue] {
        var body: [String: JSONValue] = [:]
        if let title { body[titleKey] = .string(title) }
        if let notes { body[notesKey] = .optional(trimmedOrNil(notes)) }
        if let due {
            body["due_date"] = .optional(due.value)
            // A task that gets a day is no longer "someday".
            if titleKey == "title", due.value != nil { body["someday"] = .bool(false) }
        }
        if let important { body["priority"] = .int(important ? 3 : 0) }
        if let owners { body["assignee_ids"] = .array(owners.map(JSONValue.uuid)) }
        if let waitingOn { body["waiting_on_id"] = .optional(waitingOn.value) }
        return body
    }
}
