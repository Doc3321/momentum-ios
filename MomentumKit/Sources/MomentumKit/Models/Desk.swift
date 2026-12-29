import Foundation

/// `GET /api/work/desk`: the people, projects and items behind Today, the partner's page and Projects.
public struct Desk: Codable, Equatable, Sendable {
    public var people: [DeskPerson]
    public var projects: [DeskProject]
    public var items: [DeskItem]

    public init(people: [DeskPerson] = [], projects: [DeskProject] = [], items: [DeskItem] = []) {
        self.people = people
        self.projects = projects
        self.items = items
    }
}

public struct DeskPerson: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    /// What I call them, or the name they gave themselves.
    public var name: String
    public var displayName: String?
    public var sharedProjects: Int

    public init(id: UUID, name: String, displayName: String? = nil, sharedProjects: Int = 1) {
        self.id = id
        self.name = name
        self.displayName = displayName
        self.sharedProjects = sharedProjects
    }

    /// The first word of the name, kept in its own direction inside an English sentence.
    public var short: String { name.split(separator: " ").first.map(String.init) ?? name }
    /// Every way I may write their name in a sentence.
    public var aliases: [String] {
        var all: [String] = []
        for name in [name, displayName ?? ""] {
            if let first = name.split(separator: " ").first.map(String.init), !all.contains(first) { all.append(first) }
        }
        return all
    }
    public var inSentence: String { "\u{2068}\(short)\u{2069}" }
    public var initial: String { short.prefix(1).uppercased() }
}

public struct DeskProject: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var workspaceId: UUID
    public var canWrite: Bool
    public var memberIds: [UUID]

    public init(id: UUID, name: String, workspaceId: UUID = UUID(), canWrite: Bool = true, memberIds: [UUID] = []) {
        self.id = id
        self.name = name
        self.workspaceId = workspaceId
        self.canWrite = canWrite
        self.memberIds = memberIds
    }
}

public struct DeskItem: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var projectId: UUID
    public var name: String
    public var dueDate: LocalDate?
    public var priority: Int
    public var assigneeIds: [UUID]
    public var statusId: UUID?
    public var started: Bool
    public var createdBy: UUID?
    public var createdAt: Date
    public var completedAt: Date?
    public var waitingOnId: UUID?
    public var waitingSince: Date?
    public var movedAt: Date
    public var lastMessageBy: UUID?
    public var lastMessageAt: Date?
    public var messageCount: Int
    public var canTakeBack: Bool
}

/// A question someone (or their agent) asked on an item: `GET /api/work/requests`.
public struct WorkRequest: Codable, Equatable, Identifiable, Sendable {
    public struct Asker: Codable, Equatable, Sendable {
        public var id: UUID?
        public var displayName: String?
        public var tokenName: String?
    }

    public var id: UUID
    public var itemId: UUID
    public var boardName: String
    public var askedBy: Asker
    public var question: String
    public var reason: String
    public var ifYes: String
    public var ifNo: String
    public var createdAt: Date
}

/// One thing to do, private or shared: what every list on the phone shows.
public struct Job: Codable, Equatable, Identifiable, Sendable {
    public enum Home: Codable, Equatable, Sendable {
        /// A private task: only I see it.
        case personal
        /// An item of a project: everyone on it sees it.
        case project(UUID)
    }

    public var id: UUID
    public var home: Home
    public var title: String
    public var due: LocalDate?
    public var important: Bool
    /// Who does it. Empty: nobody yet. A private task is always mine.
    public var owners: [UUID]
    public var started: Bool
    public var createdBy: UUID?
    public var completedAt: Date?
    public var completedBy: UUID?
    public var waitingOn: UUID?
    public var waitingSince: Date?
    public var movedAt: Date?
    public var lastMessageBy: UUID?
    public var lastMessageAt: Date?
    public var statusId: UUID?
    /// Private: known at once. Shared: read when the task is opened.
    public var notes: String?
    public var someday: Bool
    /// A private task that repeats or has steps stays private: a project has no place for those.
    public var staysPrivate: Bool
    /// A shared task only I touched can become private again.
    public var canTakeBack: Bool

    public init(id: UUID, home: Home = .personal, title: String, due: LocalDate? = nil, important: Bool = false, owners: [UUID] = [],
                started: Bool = false, createdBy: UUID? = nil, completedAt: Date? = nil, waitingOn: UUID? = nil, waitingSince: Date? = nil,
                movedAt: Date? = nil, notes: String? = nil, someday: Bool = false, staysPrivate: Bool = false, canTakeBack: Bool = false) {
        self.id = id
        self.home = home
        self.title = title
        self.due = due
        self.important = important
        self.owners = owners
        self.started = started
        self.createdBy = createdBy
        self.completedAt = completedAt
        self.waitingOn = waitingOn
        self.waitingSince = waitingSince
        self.movedAt = movedAt
        self.notes = notes
        self.someday = someday
        self.staysPrivate = staysPrivate
        self.canTakeBack = canTakeBack
    }

    public init(task: TaskItem, me: UUID) {
        self.init(id: task.id, title: task.title, due: task.dueDate, important: task.priority >= 3, owners: [me], createdBy: me,
                  completedAt: task.status == .done ? (task.completedAt ?? .distantPast) : nil, notes: task.notes, someday: task.someday,
                  staysPrivate: task.recurrence != nil || task.subtaskCount > 0)
    }

    public init(item: DeskItem) {
        self.init(id: item.id, home: .project(item.projectId), title: item.name, due: item.dueDate, important: item.priority >= 3,
                  owners: item.assigneeIds, started: item.started, createdBy: item.createdBy, completedAt: item.completedAt,
                  waitingOn: item.waitingOnId, waitingSince: item.waitingSince, movedAt: item.movedAt, canTakeBack: item.canTakeBack)
        lastMessageBy = item.lastMessageBy
        lastMessageAt = item.lastMessageAt
        statusId = item.statusId
    }

    public var isOpen: Bool { completedAt == nil }
    public var projectId: UUID? { if case .project(let id) = home { id } else { nil } }
    public func isLate(_ today: LocalDate) -> Bool { isOpen && (due.map { $0 < today } ?? false) }
}
