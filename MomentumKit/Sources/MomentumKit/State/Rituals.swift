import Foundation

// MARK: - Evening review flow

/// The evening review (Seneca, *On Anger* 3.36), one step per screen:
///
/// ```
/// obstacles → questions → effort → decideTasks --finish--> finishing --saveSucceeded--> finished
///                                               finishing --saveFailed--> decideTasks
/// ```
/// `obstacles` is skipped when the morning had no premeditation lines;
/// `finish` needs every open task decided (tomorrow / inbox / drop).
public enum EveningStep: String, Equatable, Sendable, CaseIterable {
    case obstacles, questions, effort, decideTasks, finishing, finished
}

public enum EveningEvent: String, Equatable, Sendable, CaseIterable {
    case next, back, finish, saveSucceeded, saveFailed
}

public struct EveningContext: Equatable, Sendable {
    public var hasObstacles: Bool
    public var allTasksDecided: Bool

    public init(hasObstacles: Bool, allTasksDecided: Bool) {
        self.hasObstacles = hasObstacles
        self.allTasksDecided = allTasksDecided
    }
}

public enum EveningMachine {
    public static func first(_ context: EveningContext) -> EveningStep {
        context.hasObstacles ? .obstacles : .questions
    }

    public static func transition(_ from: EveningStep, _ event: EveningEvent, _ context: EveningContext) -> Step<EveningStep> {
        switch (from, event) {
        case (.obstacles, .next): return .move(.questions)
        case (.obstacles, .back): return .refuse
        case (.questions, .next): return .move(.effort)
        case (.questions, .back): return context.hasObstacles ? .move(.obstacles) : .refuse
        case (.effort, .next): return .move(.decideTasks)
        case (.effort, .back): return .move(.questions)
        case (.decideTasks, .next): return .refuse
        case (.decideTasks, .back): return .move(.effort)
        case (.decideTasks, .finish): return context.allTasksDecided ? .move(.finishing) : .refuse
        case (.obstacles, .finish), (.questions, .finish), (.effort, .finish): return .refuse

        // Saving: a second tap on "Finish" is a no-op; a failure returns to the last step to retry.
        case (.finishing, .finish): return .stay
        case (.finishing, .saveSucceeded): return .move(.finished)
        case (.finishing, .saveFailed): return .move(.decideTasks)
        case (.finishing, .next), (.finishing, .back): return .refuse

        case (.finished, .finish), (.finished, .saveSucceeded): return .stay
        case (.finished, .next), (.finished, .back), (.finished, .saveFailed): return .refuse

        case (.obstacles, .saveSucceeded), (.obstacles, .saveFailed),
             (.questions, .saveSucceeded), (.questions, .saveFailed),
             (.effort, .saveSucceeded), (.effort, .saveFailed),
             (.decideTasks, .saveSucceeded), (.decideTasks, .saveFailed):
            return .refuse
        }
    }
}

/// Where an unfinished task goes at the end of the day.
public enum TaskDecision: String, Equatable, Sendable, CaseIterable {
    case tomorrow, inbox, drop

    public var label: String {
        switch self {
        case .tomorrow: "Tomorrow"
        case .inbox: "Inbox"
        case .drop: "Drop"
        }
    }

    /// The absolute write for this decision (safe to replay).
    public func endpoint(for taskId: UUID, today: LocalDate) -> Endpoint<TaskItem> {
        switch self {
        case .tomorrow: API.scheduleTask(taskId, dueDate: today.adding(days: 1))
        case .inbox: API.scheduleTask(taskId, dueDate: nil)
        case .drop: API.cancelTask(taskId)
        }
    }
}

// MARK: - Plan bodies

public struct MorningDraft: Equatable, Sendable {
    public var intention: String
    public var capacityMinutes: Int
    public var lines: [PremeditationLine]
    public var reserveClause: String

    public init(plan: Plan) {
        intention = plan.intention ?? ""
        capacityMinutes = plan.capacityMinutes
        lines = plan.premeditation
        reserveClause = plan.reserveClause ?? ""
    }

    /// Lines with an obstacle (empty rows are dropped), capped at three.
    public var cleanLines: [PremeditationLine] {
        lines.compactMap { line in
            guard let obstacle = trimmedOrNil(line.obstacle) else { return nil }
            var l = line
            l.obstacle = String(obstacle.prefix(PlanLimits.obstacle))
            l.response = trimmedOrNil(line.response).map { String($0.prefix(PlanLimits.response)) }
            return l
        }.prefix(PremeditationLine.maxPerDay).map { $0 }
    }

    public var isValid: Bool {
        intention.count <= PlanLimits.intention && reserveClause.count <= PlanLimits.reserveClause
            && PlanLimits.capacityRange.contains(capacityMinutes)
    }

    /// `PUT /api/plans/{date}` body; the practice fields only when the server has them.
    public func body(supportsPractice: Bool) -> [String: JSONValue] {
        var body: [String: JSONValue] = [
            "intention": .optional(trimmedOrNil(intention)),
            "capacity_minutes": .int(capacityMinutes),
            "planned": .bool(true),
        ]
        if supportsPractice {
            body["premeditation"] = .array(cleanLines.map(\.json))
            body["reserve_clause"] = .optional(trimmedOrNil(reserveClause))
        }
        return body
    }
}

public struct EveningDraft: Equatable, Sendable {
    public var outcomes: [UUID: ObstacleOutcome]
    public var well: String
    public var short: String
    public var next: String
    public var effort: Int?
    public var note: String
    public var decisions: [UUID: TaskDecision]

    public init(plan: Plan) {
        outcomes = Dictionary(uniqueKeysWithValues: plan.premeditation.compactMap { line in line.outcome.map { (line.id, $0) } })
        well = plan.reviewWell ?? ""
        short = plan.reviewShort ?? ""
        next = plan.reviewNext ?? ""
        effort = plan.effort
        note = plan.shutdownNote ?? ""
        decisions = [:]
    }

    public func allDecided(_ openTasks: [TaskItem]) -> Bool {
        openTasks.allSatisfy { decisions[$0.id] != nil }
    }

    /// The final `PUT` that closes the day (`shut_down: true`).
    public func body(plan: Plan) -> [String: JSONValue] {
        var body: [String: JSONValue] = [
            "shutdown_note": .optional(trimmedOrNil(note)),
            "shut_down": .bool(true),
        ]
        if plan.supportsPractice {
            let lines = plan.premeditation.map { line -> PremeditationLine in
                var l = line
                l.outcome = outcomes[line.id] ?? line.outcome
                return l
            }
            body["premeditation"] = .array(lines.map(\.json))
            body["review_well"] = .optional(trimmedOrNil(well))
            body["review_short"] = .optional(trimmedOrNil(short))
            body["review_next"] = .optional(trimmedOrNil(next))
            body["effort"] = .optional(effort.map { min(max($0, 1), 5) })
        }
        return body
    }
}

// MARK: - Today's ritual card

public enum RitualCard: Equatable, Sendable {
    case morning
    case evening
    case none

    /// Morning before noon if the day is not planned; evening from 17:00 if it is
    /// not reviewed; otherwise nothing. Never both.
    public static func pick(hour: Int, plan: Plan?) -> RitualCard {
        if hour < 12 { return plan?.isPlanned == true ? .none : .morning }
        if hour >= 17 { return plan?.isReviewed == true ? .none : .evening }
        return .none
    }
}

// MARK: - Local notification plan

public enum RitualKind: String, Sendable, CaseIterable {
    case morning, evening
}

public struct RitualTime: Equatable, Sendable, Codable {
    public var hour: Int
    public var minute: Int

    public init(hour: Int, minute: Int) {
        self.hour = min(max(hour, 0), 23)
        self.minute = min(max(minute, 0), 59)
    }

    public static let defaultMorning = RitualTime(hour: 8, minute: 0)
    public static let defaultEvening = RitualTime(hour: 21, minute: 30)
}

public struct PlannedReminder: Equatable, Sendable {
    public var kind: RitualKind
    public var date: LocalDate
    public var fireAt: Date
    /// Stable per kind and day, so rescheduling replaces instead of duplicating.
    public var identifier: String { "ritual-\(kind.rawValue)-\(date)" }
}

public enum ReminderPlanner {
    /// Reminders for the next `days` days. Today's is dropped when its time has
    /// passed or the ritual is already done (planned / reviewed); a disabled kind
    /// produces nothing.
    public static func plan(
        now: Date, timeZone: TimeZone, morning: RitualTime?, evening: RitualTime?,
        todayPlanned: Bool, todayReviewed: Bool, days: Int = 7
    ) -> [PlannedReminder] {
        let today = LocalDate.today(in: timeZone, now: now)
        var result: [PlannedReminder] = []
        for offset in 0..<max(days, 0) {
            let date = today.adding(days: offset)
            for kind in RitualKind.allCases {
                guard let time = kind == .morning ? morning : evening else { continue }
                if offset == 0 {
                    if kind == .morning && todayPlanned { continue }
                    if kind == .evening && todayReviewed { continue }
                }
                let fire = date.at(hour: time.hour, minute: time.minute, in: timeZone)
                if fire <= now { continue }
                result.append(PlannedReminder(kind: kind, date: date, fireAt: fire))
            }
        }
        return result
    }
}
