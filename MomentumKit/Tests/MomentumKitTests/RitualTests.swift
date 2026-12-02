import Foundation
import Testing
@testable import MomentumKit

@Suite("Ritual card, drafts and reminders")
struct RitualTests {
    let day = LocalDate("2026-12-01")!
    let tz = TimeZone(identifier: "Asia/Jerusalem")!

    @Test(arguments: 0..<24)
    func ritualCardByHour(hour: Int) {
        let unplanned = Plan(date: day)
        let planned = Plan(date: day, plannedAt: Date())
        let reviewed = Plan(date: day, plannedAt: Date(), shutdownAt: Date())
        switch hour {
        case 0..<12:
            #expect(RitualCard.pick(hour: hour, plan: unplanned) == .morning)
            #expect(RitualCard.pick(hour: hour, plan: nil) == .morning)
            #expect(RitualCard.pick(hour: hour, plan: planned) == .none)
        case 12..<17:
            #expect(RitualCard.pick(hour: hour, plan: unplanned) == .none)
            #expect(RitualCard.pick(hour: hour, plan: nil) == .none)
        default:
            #expect(RitualCard.pick(hour: hour, plan: planned) == .evening)
            #expect(RitualCard.pick(hour: hour, plan: nil) == .evening)
            #expect(RitualCard.pick(hour: hour, plan: reviewed) == .none)
        }
    }

    @Test func morningBodyOnlySendsPracticeFieldsWhenSupported() {
        var plan = Plan(date: day)
        plan.premeditation = [
            PremeditationLine(obstacle: "  The call slips  ", response: " send anyway "),
            PremeditationLine(obstacle: "   "),
            PremeditationLine(obstacle: "b"), PremeditationLine(obstacle: "c"), PremeditationLine(obstacle: "d"),
        ]
        var draft = MorningDraft(plan: plan)
        draft.intention = "  Calm  "
        draft.reserveClause = "unless it moves"
        let modern = draft.body(supportsPractice: true)
        #expect(modern["intention"] == .string("Calm"))
        #expect(modern["planned"] == .bool(true))
        guard case .array(let lines)? = modern["premeditation"] else {
            Issue.record("premeditation missing")
            return
        }
        #expect(lines.count == 3, "empty rows dropped, capped at three")
        #expect(lines[0]["obstacle"] == .string("The call slips"))
        #expect(lines[0]["response"] == .string("send anyway"))
        #expect(modern["reserve_clause"] == .string("unless it moves"))
        let legacy = draft.body(supportsPractice: false)
        #expect(legacy["premeditation"] == nil)
        #expect(legacy["reserve_clause"] == nil)
        #expect(Set(legacy.keys) == ["intention", "capacity_minutes", "planned"])
    }

    @Test func eveningBodyCarriesOutcomesAndShutsDown() {
        var plan = Plan(date: day)
        let line = PremeditationLine(obstacle: "x")
        plan.premeditation = [line]
        var draft = EveningDraft(plan: plan)
        draft.outcomes[line.id] = .struggled
        draft.well = "Shipped"
        draft.effort = 9
        let body = draft.body(plan: plan)
        #expect(body["shut_down"] == .bool(true))
        #expect(body["effort"] == .int(5), "effort is clamped to 1…5")
        #expect(body["review_well"] == .string("Shipped"))
        #expect(body["review_short"] == .null)
        guard case .array(let lines)? = body["premeditation"] else {
            Issue.record("premeditation missing")
            return
        }
        #expect(lines[0]["outcome"] == .string("struggled"))

        plan.supportsPractice = false
        let legacy = draft.body(plan: plan)
        #expect(Set(legacy.keys) == ["shutdown_note", "shut_down"])
    }

    @Test func everyOpenTaskNeedsADecision() {
        let a = TaskItem(id: UUID(), title: "a"), b = TaskItem(id: UUID(), title: "b")
        var draft = EveningDraft(plan: Plan(date: day))
        #expect(draft.allDecided([]))
        #expect(!draft.allDecided([a, b]))
        draft.decisions[a.id] = .tomorrow
        #expect(!draft.allDecided([a, b]))
        draft.decisions[b.id] = .drop
        #expect(draft.allDecided([a, b]))
    }

    @Test func taskDecisionWrites() {
        let id = UUID()
        let tomorrow = TaskDecision.tomorrow.endpoint(for: id, today: day)
        #expect(tomorrow.method == .patch)
        #expect(tomorrow.body?["due_date"] == .string("2026-12-02"))
        let inbox = TaskDecision.inbox.endpoint(for: id, today: day)
        #expect(inbox.body?["due_date"] == .null)
        let drop = TaskDecision.drop.endpoint(for: id, today: day)
        #expect(drop.method == .post)
        #expect(drop.path.hasSuffix("/cancel"))
    }

    @Test func remindersSkipDoneRitualsAndPastTimes() throws {
        // 07:00 local on Dec 1 (UTC+2).
        let now = try #require(MomentumJSON.parseTimestamp("2026-12-01T05:00:00Z"))
        let all = ReminderPlanner.plan(now: now, timeZone: tz, morning: .defaultMorning, evening: .defaultEvening,
                                       todayPlanned: false, todayReviewed: false, days: 2)
        #expect(all.map(\.identifier) == ["ritual-morning-2026-12-01", "ritual-evening-2026-12-01",
                                          "ritual-morning-2026-12-02", "ritual-evening-2026-12-02"])
        #expect(localHour(all[0].fireAt, in: tz) == 8)
        let planned = ReminderPlanner.plan(now: now, timeZone: tz, morning: .defaultMorning, evening: .defaultEvening,
                                           todayPlanned: true, todayReviewed: false, days: 1)
        #expect(planned.map(\.kind) == [.evening])
        let reviewed = ReminderPlanner.plan(now: now, timeZone: tz, morning: .defaultMorning, evening: .defaultEvening,
                                            todayPlanned: true, todayReviewed: true, days: 1)
        #expect(reviewed.isEmpty)
        // 09:00 local: today's morning time has passed.
        let late = try #require(MomentumJSON.parseTimestamp("2026-12-01T07:00:00Z"))
        let afterMorning = ReminderPlanner.plan(now: late, timeZone: tz, morning: .defaultMorning, evening: nil,
                                                todayPlanned: false, todayReviewed: false, days: 2)
        #expect(afterMorning.map(\.identifier) == ["ritual-morning-2026-12-02"])
        #expect(ReminderPlanner.plan(now: now, timeZone: tz, morning: nil, evening: nil, todayPlanned: false, todayReviewed: false).isEmpty)
    }

    @Test func ritualTimeClamps() {
        #expect(RitualTime(hour: 30, minute: -4) == RitualTime(hour: 23, minute: 0))
    }

    @Test func decisionDraftValidationAndBody() {
        var draft = DecisionDraft()
        #expect(!draft.isValid)
        draft.title = "Hire"
        draft.alternatives = ["A", "  ", "B"]
        draft.premortem = "Too early"
        #expect(draft.isValid)
        let withPremortem = draft.json(includePremortem: true)
        #expect(withPremortem["premortem"] == .string("Too early"))
        #expect(withPremortem["alternatives"] == .array([.string("A"), .string("B")]))
        let without = draft.json(includePremortem: false)
        #expect(without["premortem"] == nil)
        #expect(without["if_it_fails"] == nil)
    }

    @Test func snapshotOnlyForToday() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let snapshot = TodaySnapshot(date: day, tasks: [TaskItem(id: UUID(), title: "a", dueDate: day)], habits: [], savedAt: Date())
        SnapshotCache.save(snapshot, directory: dir)
        #expect(SnapshotCache.load(today: day, directory: dir)?.tasks.first?.title == "a")
        #expect(SnapshotCache.load(today: day.adding(days: 1), directory: dir) == nil)
        SnapshotCache.clear(directory: dir)
        #expect(SnapshotCache.load(today: day, directory: dir) == nil)
    }

    @Test func preferencesDefaultsAndOff() throws {
        let defaults = try #require(UserDefaults(suiteName: "test-\(UUID().uuidString)"))
        let prefs = AppPreferences(defaults: defaults)
        #expect(prefs.morning == .defaultMorning)
        #expect(prefs.evening == .defaultEvening)
        prefs.morning = RitualTime(hour: 6, minute: 45)
        prefs.evening = nil
        #expect(prefs.morning == RitualTime(hour: 6, minute: 45))
        #expect(prefs.evening == nil)
        prefs.evening = RitualTime(hour: 22, minute: 0)
        #expect(prefs.evening == RitualTime(hour: 22, minute: 0))
    }
}
