import Foundation

// MARK: - Account

public struct User: Codable, Equatable, Sendable {
    public var id: UUID
    public var email: String
    public var displayName: String
    public var timezone: String
    /// 0 = Sunday … 6 = Saturday.
    public var weekStart: Int

    public init(id: UUID, email: String, displayName: String, timezone: String, weekStart: Int) {
        self.id = id
        self.email = email
        self.displayName = displayName
        self.timezone = timezone
        self.weekStart = weekStart
    }

    public var timeZone: TimeZone { .account(timezone) }
}

/// `POST /api/auth/device/login` → 200.
public struct DeviceLogin: Codable, Equatable, Sendable {
    public var token: String
    public var expiresAt: Date?
    public var user: User
}

/// What the app keeps in the Keychain after signing in.
public struct Credentials: Codable, Equatable, Sendable {
    public var serverURL: URL
    public var token: String
    public var user: User

    public init(serverURL: URL, token: String, user: User) {
        self.serverURL = serverURL
        self.token = token
        self.user = user
    }
}

// MARK: - Tasks

public enum TaskStatus: String, Codable, Sendable, CaseIterable {
    case open, done, cancelled
}

/// A personal task (named `TaskItem` so it never shadows Swift's `Task`).
public struct TaskItem: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var projectId: UUID?
    public var parentId: UUID?
    public var habitId: UUID?
    public var title: String
    public var notes: String?
    public var status: TaskStatus
    /// 0 none, 1 low, 2 medium, 3 high.
    public var priority: Int
    public var dueDate: LocalDate?
    public var dueTime: String?
    public var someday: Bool
    public var scheduledStart: Date?
    public var estimateMinutes: Int?
    public var completedAt: Date?
    public var subtaskCount: Int
    public var subtasksDone: Int
    public var blocked: Bool
    /// Set when the task repeats; the app only needs to know that it does.
    public var recurrence: JSONValue?

    public init(
        id: UUID, title: String, status: TaskStatus = .open, priority: Int = 0, dueDate: LocalDate? = nil,
        someday: Bool = false, projectId: UUID? = nil, notes: String? = nil, estimateMinutes: Int? = nil
    ) {
        self.id = id
        self.projectId = projectId
        self.parentId = nil
        self.habitId = nil
        self.title = title
        self.notes = notes
        self.status = status
        self.priority = priority
        self.dueDate = dueDate
        self.dueTime = nil
        self.someday = someday
        self.scheduledStart = nil
        self.estimateMinutes = estimateMinutes
        self.completedAt = nil
        self.subtaskCount = 0
        self.subtasksDone = 0
        self.blocked = false
        self.recurrence = nil
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        projectId = try c.decodeIfPresent(UUID.self, forKey: .projectId)
        parentId = try c.decodeIfPresent(UUID.self, forKey: .parentId)
        habitId = try c.decodeIfPresent(UUID.self, forKey: .habitId)
        title = try c.decode(String.self, forKey: .title)
        notes = try c.decodeIfPresent(String.self, forKey: .notes)
        status = try c.decode(TaskStatus.self, forKey: .status)
        priority = try c.decodeIfPresent(Int.self, forKey: .priority) ?? 0
        dueDate = try c.decodeIfPresent(LocalDate.self, forKey: .dueDate)
        dueTime = try c.decodeIfPresent(String.self, forKey: .dueTime)
        someday = try c.decodeIfPresent(Bool.self, forKey: .someday) ?? false
        scheduledStart = try c.decodeIfPresent(Date.self, forKey: .scheduledStart)
        estimateMinutes = try c.decodeIfPresent(Int.self, forKey: .estimateMinutes)
        completedAt = try c.decodeIfPresent(Date.self, forKey: .completedAt)
        subtaskCount = try c.decodeIfPresent(Int.self, forKey: .subtaskCount) ?? 0
        subtasksDone = try c.decodeIfPresent(Int.self, forKey: .subtasksDone) ?? 0
        blocked = try c.decodeIfPresent(Bool.self, forKey: .blocked) ?? false
        recurrence = try c.decodeIfPresent(JSONValue.self, forKey: .recurrence)
    }

    /// "Overdue" is relative to the user's local today, never to UTC.
    public func isOverdue(today: LocalDate) -> Bool {
        status == .open && (dueDate.map { $0 < today } ?? false)
    }
}

public enum TaskView: String, Sendable, CaseIterable {
    case inbox, today, upcoming, someday, open, completed
}

// MARK: - Habits

public enum HabitKind: String, Codable, Sendable { case build, reduce }

public enum HabitOutcome: String, Codable, Sendable { case done, missed, skipped, pending, rest }

public struct HabitToday: Codable, Equatable, Sendable {
    public var date: LocalDate
    public var scheduled: Bool
    public var count: Int
    public var skipped: Bool
    public var note: String?
    public var outcome: HabitOutcome?
}

public struct PeriodProgress: Codable, Equatable, Sendable {
    public var done: Int
    public var required: Int
}

public struct HabitStats: Codable, Equatable, Sendable {
    public var currentStreak: Int
    public var bestStreak: Int
    public var consistency7: Double?
    public var consistency30: Double?
    public var recoveryRate: Double?
    public var period: PeriodProgress?

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        currentStreak = try c.decodeIfPresent(Int.self, forKey: .currentStreak) ?? 0
        bestStreak = try c.decodeIfPresent(Int.self, forKey: .bestStreak) ?? 0
        consistency7 = try c.decodeIfPresent(Double.self, forKey: .consistency7)
        consistency30 = try c.decodeIfPresent(Double.self, forKey: .consistency30)
        recoveryRate = try c.decodeIfPresent(Double.self, forKey: .recoveryRate)
        period = try c.decodeIfPresent(PeriodProgress.self, forKey: .period)
    }

    public init() {
        currentStreak = 0
        bestStreak = 0
        consistency7 = nil
        consistency30 = nil
        recoveryRate = nil
        period = nil
    }
}

/// `GET /api/habits` element: the habit, today's state and its stats.
public struct Habit: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var description: String?
    public var kind: HabitKind
    public var targetCount: Int
    public var unit: String?
    public var color: String?
    public var icon: String?
    public var startDate: LocalDate?
    public var archivedAt: Date?
    public var today: HabitToday
    public var stats: HabitStats

    public init(id: UUID, name: String, kind: HabitKind = .build, targetCount: Int = 1, today: HabitToday) {
        self.id = id
        self.name = name
        self.description = nil
        self.kind = kind
        self.targetCount = targetCount
        self.unit = nil
        self.color = nil
        self.icon = nil
        self.startDate = nil
        self.archivedAt = nil
        self.today = today
        self.stats = HabitStats()
    }

    /// Counts toward "x of y habits done": build habits due today (pending, done or missed),
    /// the same rule the server's `/api/today` uses.
    public var countsTowardToday: Bool {
        kind == .build && [.done, .pending, .missed].contains(today.outcome)
    }

    public var isDoneToday: Bool { today.outcome == .done }

    /// The absolute count to send for one tap. Build habits fill up to their target;
    /// reduce habits record one more occurrence. Absolute values make retries safe.
    public var countAfterTap: Int {
        switch kind {
        case .build: min(today.count + 1, max(targetCount, 1))
        case .reduce: today.count + 1
        }
    }
}

public enum HabitSummary {
    /// (done, due) over habits that count toward today.
    public static func progress(_ habits: [Habit]) -> (done: Int, due: Int) {
        let due = habits.filter(\.countsTowardToday)
        return (due.filter(\.isDoneToday).count, due.count)
    }
}

// MARK: - Today

public struct EventInstance: Codable, Equatable, Sendable, Identifiable {
    public var eventId: UUID
    public var title: String
    public var location: String?
    public var startsAt: Date
    public var endsAt: Date
    public var allDay: Bool

    public var id: String { "\(eventId)-\(startsAt.timeIntervalSince1970)" }
}

public struct TodayProgress: Codable, Equatable, Sendable {
    public var habitsDone: Int
    public var habitsDue: Int
    public var tasksDone: Int
    public var tasksOpen: Int
    public var focusMinutes: Double
}

public struct ReviewsDue: Codable, Equatable, Sendable {
    public var decisions: Int
    public var predictions: Int
}

/// `GET /api/today`.
public struct TodaySummary: Codable, Equatable, Sendable {
    public var date: LocalDate
    public var partOfDay: String
    public var progress: TodayProgress
    public var events: [EventInstance]
    public var focus: FocusSession?
    public var reviewsDue: ReviewsDue?

    /// The next event that has not ended yet (timed events first, then all-day ones).
    public func nextEvent(now: Date) -> EventInstance? {
        let upcoming = events.filter { !$0.allDay && $0.endsAt > now }.sorted { $0.startsAt < $1.startsAt }
        return upcoming.first ?? events.first(where: \.allDay)
    }
}

// MARK: - Ventures (private office portfolio)

public enum VentureStatus: String, Codable, Sendable, CaseIterable {
    case idea, active, onHold = "on_hold", done

    public var label: String {
        switch self {
        case .idea: "Idea"
        case .active: "Active"
        case .onHold: "On hold"
        case .done: "Done"
        }
    }
}

public struct Venture: Codable, Hashable, Identifiable, Sendable {
    public var projectId: UUID
    public var name: String
    public var color: String?
    public var notes: String?
    public var status: VentureStatus
    public var nextStep: String?
    public var owner: String?
    public var deadline: LocalDate?
    public var openTasks: Int
    public var doneTasks: Int
    public var overdueTasks: Int
    public var nextDue: LocalDate?

    public var id: UUID { projectId }
}
