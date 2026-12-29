import Foundation

/// Everything the lists show, as the server last sent it; my unsent edits are applied on top.
public struct Book: Codable, Equatable, Sendable {
    public var me: UUID
    public var jobs: [Job]
    public var people: [DeskPerson]
    public var projects: [DeskProject]
    public var habits: [Habit]
    public var requests: [WorkRequest]

    public init(me: UUID, jobs: [Job] = [], people: [DeskPerson] = [], projects: [DeskProject] = [], habits: [Habit] = [], requests: [WorkRequest] = []) {
        self.me = me
        self.jobs = jobs
        self.people = people
        self.projects = projects
        self.habits = habits
        self.requests = requests
    }

    public init(me: UUID, open: [TaskItem], done: [TaskItem], desk: Desk, habits: [Habit], requests: [WorkRequest]) {
        let tasks = (open + done).filter { $0.parentId == nil && $0.status != .cancelled }
        // A task finished between the two reads comes twice: the later one counts.
        var seen = Set<UUID>()
        let own = tasks.reversed().filter { seen.insert($0.id).inserted }.reversed().map { Job(task: $0, me: me) }
        self.init(me: me, jobs: own + desk.items.map(Job.init(item:)), people: desk.people, projects: desk.projects, habits: habits,
                  // My own question is not mine to answer; one my agent asked is.
                  requests: requests.filter { $0.askedBy.tokenName != nil || $0.askedBy.id != me })
    }

    public func job(_ id: UUID) -> Job? { jobs.first { $0.id == id } }
    public func project(_ id: UUID?) -> DeskProject? { id.flatMap { id in projects.first { $0.id == id } } }
    public func person(_ id: UUID?) -> DeskPerson? { id.flatMap { id in people.first { $0.id == id } } }

    // MARK: Edits

    public func applying(_ edits: some Sequence<Edit>, now: Date) -> Book {
        var book = self
        for edit in edits { book.apply(edit, now: now) }
        return book
    }

    public mutating func apply(_ edit: Edit, now: Date) {
        switch edit {
        case .addTask(let id, let title, let due):
            guard job(id) == nil else { return }
            jobs.append(Job(id: id, title: title, due: due, owners: [me], createdBy: me, movedAt: now))
        case .addItem(let id, let project, let title, let owners, let due):
            guard job(id) == nil else { return }
            jobs.append(Job(id: id, home: .project(project), title: title, due: due, owners: owners, createdBy: me, movedAt: now, canTakeBack: true))
        case .editTask(let id, let fields), .editItem(let id, let fields):
            change(id) { $0.set(fields, now: now) }
        case .completeTask(let id), .completeItem(let id):
            let me = me
            change(id) { job in
                guard job.isOpen else { return }
                job.completedAt = now
                job.completedBy = me
                job.waitingOn = nil
                job.waitingSince = nil
                job.started = false
            }
        case .reopenTask(let id), .reopenItem(let id, _):
            change(id) { $0.completedAt = nil; $0.completedBy = nil; $0.movedAt = now }
        case .deleteTask(let id), .deleteItem(let id):
            jobs.removeAll { $0.id == id }
        case .message(let id, _):
            let me = me
            change(id) { $0.lastMessageBy = me; $0.lastMessageAt = now; $0.movedAt = now }
        case .share(let task, let item, let project, let owners):
            change(task) { job in
                job.id = item
                job.home = .project(project)
                job.owners = owners
                job.movedAt = now
                job.canTakeBack = true
                job.someday = false
            }
        case .takeBack(let item, let task):
            let me = me
            change(item) { job in
                job.id = task
                job.home = .personal
                job.owners = [me]
                job.started = false
                job.waitingOn = nil
                job.waitingSince = nil
                job.canTakeBack = false
            }
        case .moveItem(let id, let project):
            let members = Set(self.project(project)?.memberIds ?? [])
            change(id) { job in
                job.home = .project(project)
                if !members.isEmpty { job.owners.removeAll { !members.contains($0) } }
                job.movedAt = now
            }
        case .answerRequest(let id, _):
            requests.removeAll { $0.id == id }
        case .logHabit(let id, _, let count):
            guard let i = habits.firstIndex(where: { $0.id == id }) else { return }
            habits[i].today.count = count
            habits[i].today.skipped = false
            habits[i].today.outcome = count >= max(habits[i].targetCount, 1) ? .done : .pending
        }
    }

    private mutating func change(_ id: UUID, _ edit: (inout Job) -> Void) {
        guard let i = jobs.firstIndex(where: { $0.id == id }) else { return }
        edit(&jobs[i])
    }
}

extension Job {
    mutating func set(_ fields: Edit.Fields, now: Date) {
        if let title = fields.title { self.title = title }
        if let notes = fields.notes { self.notes = trimmedOrNil(notes) }
        if let due = fields.due {
            self.due = due.value
            if due.value != nil { someday = false }
        }
        if let important = fields.important { self.important = important }
        if let owners = fields.owners { self.owners = owners }
        if let waitingOn = fields.waitingOn {
            self.waitingOn = waitingOn.value
            waitingSince = waitingOn.value == nil ? nil : now
        }
        movedAt = now
    }
}

/// Dates as the lists use them, all in the account's time zone.
public struct Days: Equatable, Sendable {
    public var today: LocalDate
    public var timeZone: TimeZone
    public var weekStart: Int

    public init(today: LocalDate, timeZone: TimeZone = .current, weekStart: Int = 0) {
        self.today = today
        self.timeZone = timeZone
        self.weekStart = weekStart
    }

    public var tomorrow: LocalDate { today.adding(days: 1) }
    /// The first day of next week. On the last day of a week that is tomorrow, so it is the week after.
    public var nextWeek: LocalDate {
        let start = today.startOfWeek(weekStart: weekStart).adding(days: 7)
        return start == tomorrow ? start.adding(days: 7) : start
    }

    /// Whole days since an instant, counted in calendar days; never negative.
    public func since(_ instant: Date?) -> Int? {
        instant.map { max(0, LocalDate($0, in: timeZone).days(until: today)) }
    }

    public func late(_ job: Job) -> Int { job.isLate(today) ? (job.due.map { $0.days(until: today) } ?? 0) : 0 }
}

/// Something only I can answer.
public enum Question: Equatable, Identifiable, Sendable {
    case request(WorkRequest)
    /// An item that waits on me and is not mine to do.
    case item(Job)

    public var id: UUID {
        switch self {
        case .request(let r): r.id
        case .item(let job): job.id
        }
    }
}

public extension Book {
    static let quietAfter = 4
    static let longWait = 3
    static let doneDays = 7

    private func byDue(_ a: Job, _ b: Job) -> Bool {
        if a.due != b.due { return (a.due ?? .distant) < (b.due ?? .distant) }
        if a.important != b.important { return a.important }
        return a.id.uuidString < b.id.uuidString
    }

    var mine: [Job] { jobs.filter { $0.isOpen && $0.owners.contains(me) } }
    func waitsOnMe(_ job: Job) -> Bool { job.isOpen && job.waitingOn == me && job.owners.contains(me) }

    // MARK: Today

    /// What needs an answer, longest wait first; the ones put off with "Later" go to the end.
    func questions(later: [UUID] = []) -> [Question] {
        let items = jobs.filter { $0.isOpen && $0.waitingOn == me && !$0.owners.contains(me) }
        let all = (items.map { (Question.item($0), $0.waitingSince ?? .distantPast) } + requests.map { (Question.request($0), $0.createdAt) })
            .sorted { ($0.1, $0.0.id.uuidString) < ($1.1, $1.0.id.uuidString) }.map(\.0)
        return all.filter { !later.contains($0.id) } + later.compactMap { id in all.first { $0.id == id } }
    }

    /// Due today, and what someone is waiting for me to do. The longest wait comes first.
    func now(_ days: Days) -> [Job] {
        mine.filter { !$0.isLate(days.today) && ($0.due == days.today || waitsOnMe($0)) }.sorted { a, b in
            let (x, y) = (waitsOnMe(a) ? a.waitingSince ?? .distantPast : .distantFuture, waitsOnMe(b) ? b.waitingSince ?? .distantPast : .distantFuture)
            return x == y ? byDue(a, b) : x < y
        }
    }

    func overdue(_ days: Days) -> [Job] {
        mine.filter { $0.isLate(days.today) }.sorted { $0.important != $1.important ? $0.important : byDue($0, $1) }
    }

    /// What I handed over and is still open.
    var owedToMe: [Job] {
        jobs.filter { $0.isOpen && $0.createdBy == me && !$0.owners.isEmpty && !$0.owners.contains(me) }.sorted(by: byDue)
    }

    func undated(_ days: Days) -> [Job] { mine.filter { $0.due == nil && !$0.someday && !waitsOnMe($0) }.sorted { $0.important && !$1.important } }

    func later(_ days: Days) -> [Job] {
        mine.filter { !waitsOnMe($0) && ($0.someday && $0.due == nil || ($0.due.map { $0 > days.today } ?? false)) }.sorted(by: byDue)
    }

    // MARK: One person

    struct PersonPage: Equatable, Sendable {
        public var open: Int
        public var working: [Job]
        public var notStarted: [Job]
        public var iOwe: [Job]
        public var done: [Job]
    }

    func page(of person: UUID, _ days: Days) -> PersonPage {
        let theirs = jobs.filter { $0.owners.contains(person) }
        let open = theirs.filter(\.isOpen).sorted(by: byDue)
        return PersonPage(
            open: open.count,
            working: open.filter(\.started),
            notStarted: open.filter { !$0.started },
            iOwe: mine.filter { waitsOnMe($0) && ($0.projectId.flatMap(project)?.memberIds.contains(person) ?? false) }
                .sorted { ($0.waitingSince ?? .distantPast) < ($1.waitingSince ?? .distantPast) },
            done: theirs.filter { !$0.isOpen && (days.since($0.completedAt) ?? .max) < Self.doneDays }.sorted { ($0.completedAt ?? .distantPast) > ($1.completedAt ?? .distantPast) }
        )
    }

    /// Someone else's open task that is late or that nobody touched for days, and I didn't write today.
    func shouldAsk(_ job: Job, _ days: Days) -> Bool {
        guard job.isOpen, !job.owners.isEmpty, !job.owners.contains(me), !wroteToday(job, days) else { return false }
        return job.isLate(days.today) || quiet(job, days) != nil
    }

    func wroteToday(_ job: Job, _ days: Days) -> Bool { job.lastMessageBy == me && days.since(job.lastMessageAt) == 0 }

    /// Days without a change or a message, once it is long enough to matter.
    func quiet(_ job: Job, _ days: Days) -> Int? {
        days.since(job.movedAt).flatMap { $0 >= Self.quietAfter ? $0 : nil }
    }

    // MARK: Projects

    struct ProjectRow: Equatable, Identifiable, Sendable {
        public var project: DeskProject
        public var first: Job?
        public var open: Int
        public var late: Int
        public var id: UUID { project.id }
    }

    func projectRows(_ days: Days) -> [ProjectRow] {
        projects.map { project in
            let open = jobs.filter { $0.isOpen && $0.projectId == project.id }
                .sorted { $0.started != $1.started ? $0.started : byDue($0, $1) }
            return ProjectRow(project: project, first: open.first, open: open.count, late: open.count { $0.isLate(days.today) })
        }
    }

    struct ProjectPage: Equatable, Sendable {
        public var mine: [Job]
        public var others: [(person: DeskPerson, jobs: [Job])]
        public var nobody: [Job]
        public var done: [Job]
        public var open: Int { mine.count + others.reduce(0) { $0 + $1.jobs.count } + nobody.count }

        public static func == (a: Self, b: Self) -> Bool {
            a.mine == b.mine && a.nobody == b.nobody && a.done == b.done
                && a.others.map(\.person) == b.others.map(\.person) && a.others.map(\.jobs) == b.others.map(\.jobs)
        }
    }

    /// Each open item once: mine, then the first other person who holds it, then nobody's.
    func page(ofProject id: UUID) -> ProjectPage {
        let all = jobs.filter { $0.projectId == id }
        let open = all.filter(\.isOpen).sorted(by: byDue)
        let others = open.filter { !$0.owners.contains(me) }
        let held = people.map { person in
            (person: person, jobs: others.filter { job in people.first { job.owners.contains($0.id) }?.id == person.id })
        }.filter { !$0.jobs.isEmpty }
        let named = Set(held.flatMap(\.jobs).map(\.id))
        return ProjectPage(mine: open.filter { $0.owners.contains(me) }, others: held, nobody: others.filter { !named.contains($0.id) },
                           done: all.filter { !$0.isOpen }.sorted { ($0.completedAt ?? .distantPast) > ($1.completedAt ?? .distantPast) })
    }

    // MARK: Search

    var doneLately: [Job] {
        Array(jobs.filter { !$0.isOpen && ($0.owners.contains(me) || $0.completedBy == me) }
            .sorted { ($0.completedAt ?? .distantPast) > ($1.completedAt ?? .distantPast) }.prefix(6))
    }

    /// Open ones first. Every word must appear in the title, the notes, the project or the owner's name.
    func search(_ text: String) -> [Job] {
        let words = text.lowercased().split(separator: " ")
        guard !words.isEmpty else { return [] }
        return jobs.filter { job in
            let owners = job.owners.compactMap { person($0) }.flatMap(\.aliases)
            let hay = ([job.title, job.notes ?? "", project(job.projectId)?.name ?? ""] + owners).joined(separator: " ").lowercased()
            return words.allSatisfy { hay.contains($0) }
        }.sorted { $0.isOpen != $1.isOpen ? $0.isOpen : byDue($0, $1) }
    }
}

extension LocalDate {
    static let distant = LocalDate(year: 9999, month: 12, day: 31)!
}
