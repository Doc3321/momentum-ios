import Foundation

private func id(_ value: UUID) -> String { value.uuidString.lowercased() }

/// Every endpoint the app uses, in one place. Paths are relative to `/api`.
public enum API {
    // MARK: Auth

    public static func deviceLogin(email: String, password: String, deviceName: String) -> Endpoint<DeviceLogin> {
        Endpoint(.post, "/auth/device/login", body: .object([
            "email": .string(email),
            "password": .string(password),
            "device_name": .string(deviceName),
        ]), authenticated: false)
    }

    public static func deviceLogout() -> Endpoint<NoContent> { Endpoint(.post, "/auth/device/logout") }

    public static func me() -> Endpoint<User> { Endpoint(.get, "/me") }

    // MARK: Today

    public static func today() -> Endpoint<TodaySummary> { Endpoint(.get, "/today") }

    // MARK: Desk

    public static func desk() -> Endpoint<Desk> { Endpoint(.get, "/work/desk") }
    public static func workRequests() -> Endpoint<[WorkRequest]> { Endpoint(.get, "/work/requests") }
    /// What I call someone; nil goes back to their own name.
    public static func namePerson(_ person: UUID, _ name: String?) -> Endpoint<NoContent> {
        Endpoint(.put, "/work/people/\(id(person))/name", body: .object(["name": .optional(name)]))
    }

    // MARK: Tasks

    public static func tasks(_ view: TaskView, limit: Int = 200) -> Endpoint<[TaskItem]> {
        Endpoint(.get, "/tasks", query: [
            URLQueryItem(name: "view", value: view.rawValue),
            URLQueryItem(name: "limit", value: String(limit)),
        ])
    }

    /// Open tasks of one venture (a venture is a project).
    public static func tasks(project: UUID, limit: Int = 200) -> Endpoint<[TaskItem]> {
        Endpoint(.get, "/tasks", query: [
            URLQueryItem(name: "view", value: TaskView.open.rawValue),
            URLQueryItem(name: "project_id", value: id(project)),
            URLQueryItem(name: "limit", value: String(limit)),
        ])
    }

    /// `POST /api/tasks` with a client-generated id, so a retried create cannot duplicate.
    public static func createTask(id taskId: UUID, title: String, dueDate: LocalDate?, someday: Bool = false, notes: String? = nil, project: UUID? = nil) -> Endpoint<TaskItem> {
        var body: [String: JSONValue] = ["id": .uuid(taskId), "title": .string(title)]
        if let dueDate { body["due_date"] = .date(dueDate) }
        if someday { body["someday"] = .bool(true) }
        if let notes = trimmedOrNil(notes) { body["notes"] = .string(notes) }
        if let project { body["project_id"] = .uuid(project) }
        return Endpoint(.post, "/tasks", body: .object(body))
    }

    public static func completeTask(_ taskId: UUID) -> Endpoint<TaskItem> { Endpoint(.post, "/tasks/\(id(taskId))/complete") }
    public static func reopenTask(_ taskId: UUID) -> Endpoint<TaskItem> { Endpoint(.post, "/tasks/\(id(taskId))/reopen") }
    public static func cancelTask(_ taskId: UUID) -> Endpoint<TaskItem> { Endpoint(.post, "/tasks/\(id(taskId))/cancel") }
    public static func deleteTask(_ taskId: UUID) -> Endpoint<NoContent> { Endpoint(.delete, "/tasks/\(id(taskId))") }

    /// Absolute schedule: a date (and not someday), or the inbox (no date).
    public static func scheduleTask(_ taskId: UUID, dueDate: LocalDate?) -> Endpoint<TaskItem> {
        Endpoint(.patch, "/tasks/\(id(taskId))", body: .object([
            "due_date": .optional(dueDate),
            "someday": .bool(false),
        ]))
    }

    public static func updateTask(_ taskId: UUID, title: String, notes: String?, dueDate: LocalDate?, priority: Int) -> Endpoint<TaskItem> {
        Endpoint(.patch, "/tasks/\(id(taskId))", body: .object([
            "title": .string(title),
            "notes": .optional(trimmedOrNil(notes)),
            "due_date": .optional(dueDate),
            "priority": .int(priority),
        ]))
    }

    // MARK: Habits

    public static func habits() -> Endpoint<[Habit]> { Endpoint(.get, "/habits") }

    public static func createHabit(id habitId: UUID, name: String, kind: HabitKind) -> Endpoint<Habit> {
        Endpoint(.post, "/habits", body: .object(["id": .uuid(habitId), "name": .string(name), "kind": .string(kind.rawValue)]))
    }

    /// The complete state for that day (absolute count), so retries are safe.
    public static func logHabit(_ habitId: UUID, date: LocalDate, count: Int, skipped: Bool = false) -> Endpoint<Habit> {
        Endpoint(.put, "/habits/\(id(habitId))/logs/\(date)", body: .object([
            "count": .int(max(0, count)),
            "skipped": .bool(skipped),
        ]))
    }

    public static func clearHabitLog(_ habitId: UUID, date: LocalDate) -> Endpoint<Habit> {
        Endpoint(.delete, "/habits/\(id(habitId))/logs/\(date)")
    }

    // MARK: Plans

    public static func plan(_ date: LocalDate) -> Endpoint<Plan> { Endpoint(.get, "/plans/\(date)") }

    public static func plans(from: LocalDate, to: LocalDate) -> Endpoint<[Plan]> {
        Endpoint(.get, "/plans", query: [URLQueryItem(name: "from", value: from.description), URLQueryItem(name: "to", value: to.description)])
    }

    public static func savePlan(_ date: LocalDate, body: [String: JSONValue]) -> Endpoint<Plan> {
        Endpoint(.put, "/plans/\(date)", body: .object(body))
    }

    public static func reflection(_ kind: PeriodKind, start: LocalDate) -> Endpoint<Reflection> {
        Endpoint(.get, "/reflections/\(kind.rawValue)/\(start)")
    }

    // MARK: Concerns

    public static func concerns(status: String = "all", limit: Int = 100) -> Endpoint<[Concern]> {
        Endpoint(.get, "/concerns", query: [URLQueryItem(name: "status", value: status), URLQueryItem(name: "limit", value: String(limit))])
    }

    public static func createConcern(id concernId: UUID, text: String) -> Endpoint<Concern> {
        Endpoint(.post, "/concerns", body: .object(["id": .uuid(concernId), "text": .string(text)]))
    }

    public static func sortConcern(_ concernId: UUID, control: ConcernControl?, myPart: String?) -> Endpoint<Concern> {
        Endpoint(.patch, "/concerns/\(id(concernId))", body: .object([
            "control": control.map { .string($0.rawValue) } ?? .null,
            "my_part": .optional(trimmedOrNil(myPart)),
        ]))
    }

    /// `task_id` is client-generated so a retried "act" cannot create two tasks.
    public static func actOnConcern(_ concernId: UUID, taskId: UUID, title: String?, dueDate: LocalDate?) -> Endpoint<Concern> {
        var body: [String: JSONValue] = ["task_id": .uuid(taskId), "due_date": .optional(dueDate)]
        if let title = trimmedOrNil(title) { body["title"] = .string(title) }
        return Endpoint(.post, "/concerns/\(id(concernId))/act", body: .object(body))
    }

    public static func releaseConcern(_ concernId: UUID, note: String?) -> Endpoint<Concern> {
        var body: [String: JSONValue] = [:]
        if let note = trimmedOrNil(note) { body["note"] = .string(note) }
        return Endpoint(.post, "/concerns/\(id(concernId))/release", body: .object(body))
    }

    public static func reopenConcern(_ concernId: UUID) -> Endpoint<Concern> { Endpoint(.post, "/concerns/\(id(concernId))/reopen") }
    public static func deleteConcern(_ concernId: UUID) -> Endpoint<NoContent> { Endpoint(.delete, "/concerns/\(id(concernId))") }

    // MARK: Focus

    public static func currentFocus() -> Endpoint<CurrentFocus> { Endpoint(.get, "/focus/current") }

    public static func startFocus(id sessionId: UUID, kind: FocusKind, minutes: Int, taskId: UUID?, intention: String?) -> Endpoint<FocusSession> {
        var body: [String: JSONValue] = [
            "id": .uuid(sessionId),
            "kind": .string(kind.rawValue),
            "planned_minutes": .int(min(max(minutes, 1), 480)),
        ]
        if let taskId { body["task_id"] = .uuid(taskId) }
        if let intention = trimmedOrNil(intention) { body["intention"] = .string(intention) }
        return Endpoint(.post, "/focus/sessions", body: .object(body))
    }

    public static func pauseFocus(_ sessionId: UUID) -> Endpoint<FocusSession> { Endpoint(.post, "/focus/sessions/\(id(sessionId))/pause") }
    public static func resumeFocus(_ sessionId: UUID) -> Endpoint<FocusSession> { Endpoint(.post, "/focus/sessions/\(id(sessionId))/resume") }
    public static func completeFocus(_ sessionId: UUID) -> Endpoint<FocusSession> { Endpoint(.post, "/focus/sessions/\(id(sessionId))/complete") }
    public static func abandonFocus(_ sessionId: UUID) -> Endpoint<FocusSession> { Endpoint(.post, "/focus/sessions/\(id(sessionId))/abandon") }

    // MARK: Decisions

    public static func decisions(status: String = "all") -> Endpoint<[Decision]> {
        Endpoint(.get, "/decisions", query: [URLQueryItem(name: "status", value: status)])
    }

    public static func createDecision(_ draft: DecisionDraft, includePremortem: Bool) -> Endpoint<Decision> {
        Endpoint(.post, "/decisions", body: draft.json(includePremortem: includePremortem))
    }

    public static func reviewDecision(_ decisionId: UUID, actualOutcome: String, comparison: OutcomeComparison?, reflection: String?) -> Endpoint<Decision> {
        Endpoint(.post, "/decisions/\(id(decisionId))/review", body: .object([
            "actual_outcome": .string(actualOutcome),
            "outcome_vs_expectation": comparison.map { .string($0.rawValue) } ?? .null,
            "reflection": .optional(trimmedOrNil(reflection)),
        ]))
    }

    // MARK: Ventures

    public static func portfolio() -> Endpoint<[Venture]> { Endpoint(.get, "/portfolio") }

    public static func saveVenture(_ projectId: UUID, status: VentureStatus, nextStep: String?) -> Endpoint<Venture> {
        Endpoint(.put, "/portfolio/\(id(projectId))", body: .object([
            "status": .string(status.rawValue),
            "next_step": .optional(trimmedOrNil(nextStep)),
        ]))
    }

    // MARK: Work

    public static func myWork() -> Endpoint<MyWork> { Endpoint(.get, "/work/my-work") }
    public static func waiting() -> Endpoint<WaitingLists> { Endpoint(.get, "/work/waiting") }
    public static func workspaces() -> Endpoint<[WorkspaceSummary]> { Endpoint(.get, "/work/workspaces") }
    public static func boards(workspace: UUID) -> Endpoint<[BoardSummary]> { Endpoint(.get, "/work/workspaces/\(id(workspace))/boards") }
    public static func board(_ boardId: UUID) -> Endpoint<BoardPayload> { Endpoint(.get, "/work/boards/\(id(boardId))") }
    public static func item(_ itemId: UUID) -> Endpoint<ItemDetail> { Endpoint(.get, "/work/items/\(id(itemId))") }

    /// The id is made on the device, so a retried save never adds the item twice.
    public static func createItem(id itemId: UUID, board: UUID, name: String, assignees: [UUID], dueDate: LocalDate?) -> Endpoint<BoardItem> {
        var body: [String: JSONValue] = ["id": .uuid(itemId), "name": .string(name), "assignee_ids": .array(assignees.map { .uuid($0) })]
        if let dueDate { body["due_date"] = .date(dueDate) }
        return Endpoint(.post, "/work/boards/\(id(board))/items", body: .object(body))
    }

    public static func updateItem(_ itemId: UUID, _ fields: [String: JSONValue]) -> Endpoint<NoContent> {
        Endpoint(.patch, "/work/items/\(id(itemId))", body: .object(fields))
    }

    public static func addItemUpdate(_ itemId: UUID, body: String) -> Endpoint<ItemUpdate> {
        Endpoint(.post, "/work/items/\(id(itemId))/updates", body: .object(["body": .string(body)]))
    }

    public static func notes(workspace: UUID, limit: Int = 50) -> Endpoint<[MeetingNote]> {
        Endpoint(.get, "/work/workspaces/\(id(workspace))/notes", query: [URLQueryItem(name: "limit", value: String(limit))])
    }

    public static func note(_ noteId: UUID) -> Endpoint<MeetingNote> { Endpoint(.get, "/work/notes/\(id(noteId))") }

    public static func workDecisions(workspace: UUID, query: String? = nil, limit: Int = 50) -> Endpoint<[WorkDecision]> {
        var items = [URLQueryItem(name: "limit", value: String(limit))]
        if let q = trimmedOrNil(query) { items.append(URLQueryItem(name: "q", value: q)) }
        return Endpoint(.get, "/work/workspaces/\(id(workspace))/decisions", query: items)
    }

    public static func createWorkDecision(workspace: UUID, id decisionId: UUID, title: String, decision: String, rationale: String?, decidedOn: LocalDate?) -> Endpoint<WorkDecision> {
        var body: [String: JSONValue] = ["id": .uuid(decisionId), "title": .string(title), "decision": .string(decision)]
        if let r = trimmedOrNil(rationale) { body["rationale"] = .string(r) }
        if let decidedOn { body["decided_on"] = .date(decidedOn) }
        return Endpoint(.post, "/work/workspaces/\(id(workspace))/decisions", body: .object(body))
    }
}

/// The fields of a new private decision, validated before sending.
public struct DecisionDraft: Equatable, Sendable {
    public var id: UUID
    public var title: String
    public var context: String
    public var intuition: String
    /// 0…1, or nil when not given.
    public var intuitionConfidence: Double?
    public var alternatives: [String]
    public var expectedOutcome: String
    public var confidence: Double?
    public var choice: String
    public var premortem: String
    public var ifItFails: String
    public var reviewOn: LocalDate?

    public init(id: UUID = UUID()) {
        self.id = id
        title = ""
        context = ""
        intuition = ""
        intuitionConfidence = nil
        alternatives = []
        expectedOutcome = ""
        confidence = nil
        choice = ""
        premortem = ""
        ifItFails = ""
        reviewOn = nil
    }

    public var isValid: Bool {
        guard let t = trimmedOrNil(title), t.count <= 200 else { return false }
        return premortem.count <= 2000 && ifItFails.count <= 1000 && alternatives.count <= 12
    }

    public func json(includePremortem: Bool) -> JSONValue {
        var body: [String: JSONValue] = [
            "id": .uuid(id),
            "title": .string(title.trimmingCharacters(in: .whitespacesAndNewlines)),
            "context": .optional(trimmedOrNil(context)),
            "initial_intuition": .optional(trimmedOrNil(intuition)),
            "intuition_confidence": .optional(intuitionConfidence),
            "alternatives": .array(alternatives.compactMap(trimmedOrNil).map(JSONValue.string)),
            "expected_outcome": .optional(trimmedOrNil(expectedOutcome)),
            "confidence": .optional(confidence),
            "choice": .optional(trimmedOrNil(choice)),
            "review_on": .optional(reviewOn),
        ]
        if includePremortem {
            body["premortem"] = .optional(trimmedOrNil(premortem))
            body["if_it_fails"] = .optional(trimmedOrNil(ifItFails))
        }
        return .object(body)
    }
}
