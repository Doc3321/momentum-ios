import Foundation

// MARK: - Daily plan (morning premeditation + evening review)

public enum ObstacleOutcome: String, Codable, Sendable, CaseIterable {
    case didntHappen = "didnt_happen", handled, struggled

    public var label: String {
        switch self {
        case .didntHappen: "Didn't happen"
        case .handled: "Handled"
        case .struggled: "Struggled"
        }
    }
}

/// One "if this happens → I will" line (praemeditatio). At most three per day.
public struct PremeditationLine: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var obstacle: String
    public var response: String?
    public var taskId: UUID?
    public var outcome: ObstacleOutcome?

    public init(id: UUID = UUID(), obstacle: String, response: String? = nil, taskId: UUID? = nil, outcome: ObstacleOutcome? = nil) {
        self.id = id
        self.obstacle = obstacle
        self.response = response
        self.taskId = taskId
        self.outcome = outcome
    }

    public var json: JSONValue {
        .object([
            "id": .uuid(id),
            "obstacle": .string(obstacle),
            "response": .optional(response),
            "task_id": .optional(taskId),
            "outcome": outcome.map { .string($0.rawValue) } ?? .null,
        ])
    }

    public static let maxPerDay = 3
}

public struct DayLoad: Codable, Equatable, Sendable {
    public var tasksTotal: Int
    public var tasksDone: Int
    public var plannedMinutes: Int
    public var remainingMinutes: Int
    public var unestimated: Int
    public var carryover: Int
}

/// `GET/PUT /api/plans/{date}`.
///
/// `supportsPractice` is true when the server returned the December 2026
/// fields (`premeditation` key present). Older servers reject unknown fields
/// in PUT, so the app only sends them when this is true.
public struct Plan: Codable, Equatable, Sendable {
    public var date: LocalDate
    public var intention: String?
    public var capacityMinutes: Int
    public var plannedAt: Date?
    public var shutdownAt: Date?
    public var shutdownNote: String?
    public var updatedAt: Date?
    public var load: DayLoad?
    public var premeditation: [PremeditationLine]
    public var reserveClause: String?
    public var reviewWell: String?
    public var reviewShort: String?
    public var reviewNext: String?
    public var effort: Int?
    public var supportsPractice: Bool

    public var isPlanned: Bool { plannedAt != nil }
    public var isReviewed: Bool { shutdownAt != nil }

    public init(date: LocalDate, capacityMinutes: Int = 360, plannedAt: Date? = nil, shutdownAt: Date? = nil, supportsPractice: Bool = true) {
        self.date = date
        self.intention = nil
        self.capacityMinutes = capacityMinutes
        self.plannedAt = plannedAt
        self.shutdownAt = shutdownAt
        self.shutdownNote = nil
        self.updatedAt = nil
        self.load = nil
        self.premeditation = []
        self.reserveClause = nil
        self.reviewWell = nil
        self.reviewShort = nil
        self.reviewNext = nil
        self.effort = nil
        self.supportsPractice = supportsPractice
    }

    enum CodingKeys: String, CodingKey {
        case date, intention, capacityMinutes, plannedAt, shutdownAt, shutdownNote, updatedAt, load
        case premeditation, reserveClause, reviewWell, reviewShort, reviewNext, effort, supportsPractice
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        date = try c.decode(LocalDate.self, forKey: .date)
        intention = try c.decodeIfPresent(String.self, forKey: .intention)
        capacityMinutes = try c.decodeIfPresent(Int.self, forKey: .capacityMinutes) ?? 360
        plannedAt = try c.decodeIfPresent(Date.self, forKey: .plannedAt)
        shutdownAt = try c.decodeIfPresent(Date.self, forKey: .shutdownAt)
        shutdownNote = try c.decodeIfPresent(String.self, forKey: .shutdownNote)
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt)
        load = try c.decodeIfPresent(DayLoad.self, forKey: .load)
        let lines = try c.decodeIfPresent([PremeditationLine].self, forKey: .premeditation)
        premeditation = lines ?? []
        reserveClause = try c.decodeIfPresent(String.self, forKey: .reserveClause)
        reviewWell = try c.decodeIfPresent(String.self, forKey: .reviewWell)
        reviewShort = try c.decodeIfPresent(String.self, forKey: .reviewShort)
        reviewNext = try c.decodeIfPresent(String.self, forKey: .reviewNext)
        effort = try c.decodeIfPresent(Int.self, forKey: .effort)
        // Our own cache writes the flag; a server response tells us by the key's presence.
        supportsPractice = try c.decodeIfPresent(Bool.self, forKey: .supportsPractice)
            ?? c.contains(.premeditation)
    }
}

public enum PlanLimits {
    public static let intention = 280
    public static let obstacle = 200
    public static let response = 280
    public static let reserveClause = 140
    public static let reviewAnswer = 2000
    public static let capacityRange = 30...960
}

// MARK: - Concerns (dichotomy of control)

public enum ConcernControl: String, Codable, Sendable, CaseIterable {
    case mine, partly, notMine = "not_mine"

    public var label: String {
        switch self {
        case .mine: "Up to me"
        case .partly: "Partly"
        case .notMine: "Not up to me"
        }
    }
}

public enum ConcernStatus: String, Codable, Sendable, CaseIterable {
    case open, acted, released
}

public struct Concern: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var text: String
    public var control: ConcernControl?
    public var myPart: String?
    public var status: ConcernStatus
    public var taskId: UUID?
    public var releaseNote: String?
    public var createdAt: Date
    public var updatedAt: Date?
    public var resolvedAt: Date?
}

// MARK: - Decisions (private journal with pre-mortem)

public enum OutcomeComparison: String, Codable, Sendable, CaseIterable {
    case better, asExpected = "as_expected", worse

    public var label: String {
        switch self {
        case .better: "Better"
        case .asExpected: "As expected"
        case .worse: "Worse"
        }
    }
}

public struct Decision: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var title: String
    public var context: String?
    public var initialIntuition: String?
    public var intuitionConfidence: Double?
    public var alternatives: [String]
    public var expectedOutcome: String?
    public var confidence: Double?
    public var choice: String?
    public var decidedOn: LocalDate?
    public var reviewOn: LocalDate?
    public var actualOutcome: String?
    public var outcomeVsExpectation: OutcomeComparison?
    public var reflection: String?
    public var reviewedAt: Date?
    public var createdAt: Date
    public var premortem: String?
    public var ifItFails: String?
    /// True when the server returned the pre-mortem fields (the key is present).
    public var supportsPremortem: Bool

    enum CodingKeys: String, CodingKey {
        case id, title, context, initialIntuition, intuitionConfidence, alternatives, expectedOutcome, confidence
        case choice, decidedOn, reviewOn, actualOutcome, outcomeVsExpectation, reflection, reviewedAt, createdAt
        case premortem, ifItFails, supportsPremortem
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        title = try c.decode(String.self, forKey: .title)
        context = try c.decodeIfPresent(String.self, forKey: .context)
        initialIntuition = try c.decodeIfPresent(String.self, forKey: .initialIntuition)
        intuitionConfidence = try c.decodeIfPresent(Double.self, forKey: .intuitionConfidence)
        alternatives = try c.decodeIfPresent([String].self, forKey: .alternatives) ?? []
        expectedOutcome = try c.decodeIfPresent(String.self, forKey: .expectedOutcome)
        confidence = try c.decodeIfPresent(Double.self, forKey: .confidence)
        choice = try c.decodeIfPresent(String.self, forKey: .choice)
        decidedOn = try c.decodeIfPresent(LocalDate.self, forKey: .decidedOn)
        reviewOn = try c.decodeIfPresent(LocalDate.self, forKey: .reviewOn)
        actualOutcome = try c.decodeIfPresent(String.self, forKey: .actualOutcome)
        outcomeVsExpectation = try c.decodeIfPresent(OutcomeComparison.self, forKey: .outcomeVsExpectation)
        reflection = try c.decodeIfPresent(String.self, forKey: .reflection)
        reviewedAt = try c.decodeIfPresent(Date.self, forKey: .reviewedAt)
        createdAt = try c.decode(Date.self, forKey: .createdAt)
        premortem = try c.decodeIfPresent(String.self, forKey: .premortem)
        ifItFails = try c.decodeIfPresent(String.self, forKey: .ifItFails)
        supportsPremortem = try c.decodeIfPresent(Bool.self, forKey: .supportsPremortem) ?? c.contains(.premortem)
    }

    public var isReviewed: Bool { reviewedAt != nil }

    public func isDueForReview(today: LocalDate) -> Bool {
        !isReviewed && (reviewOn.map { $0 <= today } ?? false)
    }
}

// MARK: - Focus

public enum FocusKind: String, Codable, Sendable, CaseIterable {
    case pomodoro, custom, deepWork = "deep_work", breakTime = "break"
}

public enum FocusStatus: String, Codable, Sendable { case active, completed, abandoned, expired }

/// A focus session as `SessionView` (session + server-computed timing).
public struct FocusSession: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var kind: FocusKind
    public var taskId: UUID?
    public var taskTitle: String?
    public var intention: String?
    public var plannedMinutes: Int
    public var startedAt: Date
    public var pausedAt: Date?
    public var pausedSeconds: Int
    public var endedAt: Date?
    public var status: FocusStatus
    public var serverNow: Date?

    public init(
        id: UUID, kind: FocusKind = .pomodoro, plannedMinutes: Int, startedAt: Date, pausedAt: Date? = nil,
        pausedSeconds: Int = 0, endedAt: Date? = nil, status: FocusStatus = .active, serverNow: Date? = nil
    ) {
        self.id = id
        self.kind = kind
        self.taskId = nil
        self.taskTitle = nil
        self.intention = nil
        self.plannedMinutes = plannedMinutes
        self.startedAt = startedAt
        self.pausedAt = pausedAt
        self.pausedSeconds = pausedSeconds
        self.endedAt = endedAt
        self.status = status
        self.serverNow = serverNow
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        kind = try c.decode(FocusKind.self, forKey: .kind)
        taskId = try c.decodeIfPresent(UUID.self, forKey: .taskId)
        taskTitle = try c.decodeIfPresent(String.self, forKey: .taskTitle)
        intention = try c.decodeIfPresent(String.self, forKey: .intention)
        plannedMinutes = try c.decode(Int.self, forKey: .plannedMinutes)
        startedAt = try c.decode(Date.self, forKey: .startedAt)
        pausedAt = try c.decodeIfPresent(Date.self, forKey: .pausedAt)
        pausedSeconds = try c.decodeIfPresent(Int.self, forKey: .pausedSeconds) ?? 0
        endedAt = try c.decodeIfPresent(Date.self, forKey: .endedAt)
        status = try c.decode(FocusStatus.self, forKey: .status)
        serverNow = try c.decodeIfPresent(Date.self, forKey: .serverNow)
    }

    public var title: String {
        trimmedOrNil(intention) ?? trimmedOrNil(taskTitle) ?? "Focus"
    }
}

/// `GET /api/focus/current`.
public struct CurrentFocus: Codable, Equatable, Sendable {
    public var session: FocusSession?
    public var serverNow: Date
}

// MARK: - Reflections (weekly / monthly review)

public enum PeriodKind: String, Codable, Sendable { case week, month }

public struct Reflection: Codable, Equatable, Sendable {
    public var kind: PeriodKind
    public var periodStart: LocalDate
    public var wentWell: String?
    public var didntGoWell: String?
    public var nextFocus: String?
    public var perspective: String?
    public var updatedAt: Date?

    public var isEmpty: Bool {
        [wentWell, didntGoWell, nextFocus, perspective].allSatisfy { trimmedOrNil($0) == nil }
    }
}
