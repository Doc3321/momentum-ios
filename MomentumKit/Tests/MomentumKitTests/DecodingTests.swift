import Foundation
import Testing
@testable import MomentumKit

func fixture(_ name: String) throws -> Data {
    let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
    return try Data(contentsOf: url)
}

func decode<T: Decodable>(_ type: T.Type, _ name: String) throws -> T {
    try MomentumJSON.decoder().decode(T.self, from: fixture(name))
}

@Suite("Decoding real API payloads")
struct DecodingTests {
    @Test func deviceLogin() throws {
        let login = try decode(DeviceLogin.self, "device_login")
        #expect(login.token == "test-device-token")
        #expect(login.user.displayName == "Owner")
        #expect(login.user.timeZone.identifier == "Asia/Jerusalem")
        #expect(login.user.weekStart == 0)
        #expect(login.expiresAt != nil)
    }

    @Test func tasksIncludingTransitionResult() throws {
        let tasks = try decode([TaskItem].self, "tasks")
        #expect(tasks.count == 2)
        #expect(tasks[0].title == "Send revised term sheet")
        #expect(tasks[0].dueDate == LocalDate("2026-12-01"))
        #expect(tasks[0].priority == 3)
        #expect(tasks[0].subtaskCount == 2)
        #expect(tasks[1].status == .done)
        #expect(tasks[1].completedAt != nil)
        #expect(tasks[1].scheduledStart != nil)
    }

    @Test func habitsWithStats() throws {
        let habits = try decode([Habit].self, "habits")
        #expect(habits.count == 3)
        #expect(habits[0].stats.consistency7 == 0.857)
        #expect(habits[0].today.outcome == .pending)
        #expect(habits[1].isDoneToday)
        #expect(habits[2].kind == .reduce)
        #expect(habits[2].today.outcome == .rest)
        let progress = HabitSummary.progress(habits)
        #expect(progress.done == 1)
        #expect(progress.due == 2)
    }

    @Test func habitTapCountsAreAbsolute() throws {
        var habits = try decode([Habit].self, "habits")
        #expect(habits[0].countAfterTap == 1)
        #expect(habits[1].countAfterTap == 8, "a full build habit stays at its target")
        habits[1].today.count = 3
        #expect(habits[1].countAfterTap == 4)
        #expect(habits[2].countAfterTap == 1, "reduce habits record one more occurrence")
    }

    @Test func todaySummary() throws {
        let today = try decode(TodaySummary.self, "today")
        #expect(today.progress.focusMinutes == 52.5)
        #expect(today.events.count == 2)
        #expect(today.reviewsDue?.decisions == 1)
        let beforeCall = try #require(MomentumJSON.parseTimestamp("2026-12-01T10:00:00Z"))
        #expect(today.nextEvent(now: beforeCall)?.title == "Board call")
        let afterCall = try #require(MomentumJSON.parseTimestamp("2026-12-01T15:00:00Z"))
        #expect(today.nextEvent(now: afterCall)?.title == "Holiday")
    }

    @Test func planWithPractice() throws {
        let plan = try decode(Plan.self, "plan_v2")
        #expect(plan.supportsPractice)
        #expect(plan.isPlanned)
        #expect(!plan.isReviewed)
        #expect(plan.premeditation.count == 2)
        #expect(plan.premeditation[1].outcome == .handled)
        #expect(plan.reserveClause == "unless the bank call moves")
        #expect(plan.load?.carryover == 1)
    }

    @Test func legacyPlanHidesPractice() throws {
        let plan = try decode(Plan.self, "plan_legacy")
        #expect(!plan.supportsPractice)
        #expect(plan.premeditation.isEmpty)
        #expect(plan.capacityMinutes == 420)
        #expect(plan.updatedAt == nil)
    }

    @Test func planCacheRoundTripKeepsCapability() throws {
        let legacy = try decode(Plan.self, "plan_legacy")
        let data = try MomentumJSON.encoder().encode(legacy)
        let back = try MomentumJSON.decoder().decode(Plan.self, from: data)
        #expect(back == legacy)
        let v2 = try decode(Plan.self, "plan_v2")
        let v2back = try MomentumJSON.decoder().decode(Plan.self, from: MomentumJSON.encoder().encode(v2))
        #expect(v2back.supportsPractice)
        #expect(v2back.premeditation == v2.premeditation)
        #expect(v2back.reserveClause == v2.reserveClause)
        // The cache keeps millisecond precision; the server sends microseconds.
        let drift = try abs(#require(v2back.plannedAt).timeIntervalSince(#require(v2.plannedAt)))
        #expect(drift < 0.001)
    }

    @Test func concerns() throws {
        let concerns = try decode([Concern].self, "concerns")
        #expect(concerns[0].control == .partly)
        #expect(concerns[0].status == .acted)
        #expect(concerns[1].control == nil)
        #expect(concerns[1].resolvedAt == nil)
    }

    @Test func decisionsWithAndWithoutPremortem() throws {
        let decisions = try decode([Decision].self, "decisions")
        #expect(decisions[0].supportsPremortem)
        #expect(decisions[0].ifItFails == "Switch to fractional within a month")
        #expect(decisions[0].alternatives.count == 2)
        #expect(decisions[0].isDueForReview(today: LocalDate("2026-12-01")!))
        #expect(!decisions[1].supportsPremortem)
        #expect(decisions[1].outcomeVsExpectation == .asExpected)
        #expect(decisions[1].isReviewed)
    }

    @Test func focusCurrent() throws {
        let current = try decode(CurrentFocus.self, "focus_current")
        let session = try #require(current.session)
        #expect(session.kind == .deepWork)
        #expect(session.pausedSeconds == 120)
        #expect(session.title == "Draft the memo")
        #expect(FocusPhase.of(session) == .running)
    }

    @Test func myWorkLegacyArray() throws {
        let work = try decode(MyWork.self, "my_work_legacy")
        #expect(!work.supportsWaiting)
        #expect(work.assigned.count == 1)
        #expect(work.assigned[0].statusLabel == "Working on it")
    }

    @Test func myWorkWithWaitingLists() throws {
        let work = try decode(MyWork.self, "my_work")
        #expect(work.supportsWaiting)
        #expect(work.waitingOnMe.count == 1)
        #expect(work.iAmWaitingOn.isEmpty)
        #expect(work.waitingOnMe[0].waitingOnId != nil)
        let back = try MomentumJSON.decoder().decode(MyWork.self, from: MomentumJSON.encoder().encode(work))
        #expect(back == work)
    }

    @Test func waitingLists() throws {
        let waiting = try decode(WaitingLists.self, "waiting")
        #expect(waiting.waitingOnMe.count == 1)
        #expect(waiting.waitingOnMe[0].waitingOnName == "Owner")
        #expect(waiting.waitingOnMe[0].waitingSince != nil)
        #expect(waiting.iAmWaitingOn[0].waitingOnName == "Partner")
        #expect(waiting.iAmWaitingOn[0].dueDate == nil)
    }

    @Test func boardSectionsFollowGroupOrderAndHideSubitems() throws {
        let board = try decode(BoardPayload.self, "board")
        #expect(board.role == .member)
        #expect(board.role.canWrite)
        #expect(board.members.count == 2)
        let sections = board.sections
        #expect(sections.count == 1)
        #expect(sections[0].group.name == "This week")
        #expect(sections[0].items.map(\.name) == ["Pitch deck v3"])
        #expect(board.items[0].waitingOnId != nil)
        #expect(board.items[1].waitingOnId == nil)
    }

    @Test func itemDetailFlattened() throws {
        let item = try decode(ItemDetail.self, "item")
        #expect(item.item.name == "Pitch deck v3")
        #expect(item.description == "Use the new numbers")
        #expect(item.updates.count == 1)
        #expect(item.updates[0].author.displayName == nil)
    }

    @Test func portfolio() throws {
        let ventures = try decode([Venture].self, "portfolio")
        #expect(ventures[0].status == .onHold)
        #expect(ventures[0].deadline == LocalDate("2027-01-15"))
    }

    @Test func workNotesAndDecisions() throws {
        let notes = try decode([MeetingNote].self, "notes")
        #expect(notes[0].actionItems?.count == 1)
        #expect(notes[0].actionCount == 1)
        let decisions = try decode([WorkDecision].self, "work_decisions")
        #expect(decisions[0].author?.displayName == "Owner")
    }

    @Test func errorEnvelope() throws {
        let error = APIError.from(status: 422, data: try fixture("error_validation"), retryAfter: nil)
        #expect(error == .validation(message: "Some fields are invalid.", fields: ["password": "invalid_credentials"]))
        #expect(error.userMessage.contains("email or password is wrong"))
    }

    @Test(arguments: [
        (401, "unauthorized"), (404, "not_found"), (409, "conflict"), (403, "forbidden"), (429, "rate_limited"), (500, "internal_error"),
    ])
    func statusMapping(status: Int, code: String) {
        let body = Data(#"{"error":{"code":"\#(code)","message":"m"}}"#.utf8)
        let error = APIError.from(status: status, data: body, retryAfter: "3")
        switch status {
        case 401: #expect(error == .unauthorized)
        case 404: #expect(error == .notFound)
        case 409: #expect(error == .conflict(code: code, message: "m"))
        case 403: #expect(error == .forbidden(code: code, message: "m"))
        case 429: #expect(error == .rateLimited(retryAfter: 3))
        default: #expect(error == .server(status: 500, code: code, message: "m"))
        }
    }

    @Test func nonJSONErrorBodyStillMaps() {
        let error = APIError.from(status: 422, data: Data("Failed to deserialize".utf8), retryAfter: nil)
        guard case .validation(_, let fields) = error else {
            Issue.record("expected validation")
            return
        }
        #expect(fields.isEmpty)
    }
}

@Suite("Timestamps")
struct TimestampTests {
    @Test(arguments: [
        "2026-12-01T10:00:00Z", "2026-12-01T10:00:00.000Z", "2026-12-01T10:00:00.123456789Z",
        "2026-12-01T12:00:00+02:00", "2026-12-01T05:00:00-05:00", "2026-12-01T10:00:00.5+00:00",
    ])
    func parsesChronoForms(raw: String) throws {
        let date = try #require(MomentumJSON.parseTimestamp(raw))
        let base = try #require(MomentumJSON.parseTimestamp("2026-12-01T10:00:00Z"))
        #expect(abs(date.timeIntervalSince(base)) < 1)
    }

    @Test(arguments: ["", "2026-12-01", "2026-13-01T10:00:00Z", "yesterday", "2026-12-01T10:00:00"])
    func rejectsGarbage(raw: String) {
        #expect(MomentumJSON.parseTimestamp(raw) == nil)
    }

    @Test func fractionalPrecision() throws {
        let a = try #require(MomentumJSON.parseTimestamp("2026-12-01T10:00:00.250Z"))
        let b = try #require(MomentumJSON.parseTimestamp("2026-12-01T10:00:00Z"))
        #expect(abs(a.timeIntervalSince(b) - 0.25) < 0.001)
    }
}
