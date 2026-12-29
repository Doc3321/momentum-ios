import Foundation
import Testing
@testable import MomentumKit

private let me = UUID(), sam = UUID(), kim = UUID()
private let harbor = DeskProject(id: UUID(), name: "Harbor", memberIds: [me, sam])
private let office = DeskProject(id: UUID(), name: "Harbor Office", memberIds: [me, sam])
private let solo = DeskProject(id: UUID(), name: "Cedar", memberIds: [me, kim])
/// Wednesday.
private let today = LocalDate("2026-12-23")!
private let days = Days(today: today, timeZone: TimeZone(identifier: "UTC")!, weekStart: 0)
private let now = today.at(hour: 12, minute: 0, in: TimeZone(identifier: "UTC")!)
private func ago(_ n: Double) -> Date { now.addingTimeInterval(-n * 86_400) }

private func book(_ jobs: [Job] = []) -> Book {
    Book(me: me, jobs: jobs, people: [DeskPerson(id: sam, name: "Sam", displayName: "סם כהן", sharedProjects: 2), DeskPerson(id: kim, name: "Kim Lee")],
         projects: [harbor, office, solo])
}

private func job(_ title: String, _ due: Int? = nil, in project: DeskProject? = nil, by owners: [UUID] = [me], from: UUID = me) -> Job {
    Job(id: UUID(), home: project.map { .project($0.id) } ?? .personal, title: title, due: due.map { today.adding(days: $0) }, owners: owners, createdBy: from, movedAt: now)
}

private func with(_ job: Job, _ change: (inout Job) -> Void) -> Job {
    var job = job
    change(&job)
    return job
}

@Suite("Delivery machine")
struct DeliveryTests {
    @Test func everyPhaseAndEvent() {
        typealias S = Step<DeliveryPhase>
        // undo, release, start, sent, offline, refused
        let expected: [DeliveryPhase: [S]] = [
            .held: [.move(.takenBack), .move(.queued), .refuse, .refuse, .refuse, .refuse],
            .queued: [.refuse, .stay, .move(.sending), .refuse, .stay, .refuse],
            .sending: [.refuse, .stay, .stay, .move(.delivered), .move(.queued), .move(.dropped)],
            .delivered: [.refuse, .refuse, .refuse, .stay, .refuse, .refuse],
            .takenBack: [.stay, .refuse, .refuse, .refuse, .refuse, .refuse],
            .dropped: [.refuse, .refuse, .refuse, .refuse, .refuse, .stay],
        ]
        for phase in DeliveryPhase.allCases {
            for (i, event) in DeliveryEvent.allCases.enumerated() {
                #expect(DeliveryMachine.transition(phase, event) == expected[phase]![i], "\(phase) × \(event)")
            }
        }
    }

    @Test func onlyTheLastIsHeldAndTheyLeaveInOrder() {
        var box = Outbox()
        let a = Action(label: "A", edits: [.completeTask(UUID())]), b = Action(label: "B", edits: [.deleteTask(UUID()), .completeTask(UUID())])
        box.add(a, held: true)
        #expect(box.held?.id == a.id && box.next == nil && box.unsent == 0)
        box.add(b, held: true)
        #expect(box.held?.id == b.id && box.next?.id == a.id)
        box.add(b, held: true)
        #expect(box.entries.count == 2, "the same action twice counts once")
        let started = box.apply(.start, to: a.id)
        #expect(started && box.isSending && box.next == nil)
        box.arrived(a.id)
        let sent = box.apply(.sent, to: a.id)
        #expect(sent && box.entries.map(\.id) == [b.id])
        let undone = box.apply(.undo, to: b.id), again = box.apply(.undo, to: b.id)
        #expect(undone && !again && box.entries.isEmpty)
        box.add(Action(label: "Nothing", edits: []), held: true)
        #expect(box.entries.isEmpty)
    }

    @Test func offlineKeepsWhatArrivedAndARestartSendsTheRest() throws {
        var box = Outbox()
        let a = Action(label: "A", edits: [.completeTask(UUID()), .completeTask(UUID())])
        box.add(a, held: false)
        box.apply(.start, to: a.id)
        box.arrived(a.id)
        box.apply(.offline, to: a.id)
        #expect(box.next?.pending == [a.edits[1]])
        box.apply(.start, to: a.id)
        box.add(Action(label: "B", edits: [.deleteItem(UUID())]), held: true)
        let back = Outbox.restored(try JSONDecoder().decode(Outbox.self, from: JSONEncoder().encode(box)))
        #expect(back.entries.map(\.phase) == [.queued, .queued] && back.next?.delivered == 1 && back.held == nil)
        #expect(a.key(0) != a.key(1))
    }
}

@Suite("Lists")
struct BookTests {
    @Test func todayShowsEachThingOnce() {
        let waits = with(job("Texts", in: harbor)) { $0.waitingOn = me; $0.waitingSince = ago(4) }
        let lateWaits = with(job("Late", -1, in: harbor)) { $0.waitingOn = me; $0.waitingSince = ago(9) }
        let someday = with(job("Guitar")) { $0.someday = true }
        let star = with(job("Lease", -2)) { $0.important = true }
        let theirs = job("Domain", in: harbor, by: [sam]), question = with(job("Go?", in: harbor, by: [sam], from: sam)) { $0.waitingOn = me }
        let done = with(job("Done", 0)) { $0.completedAt = now }
        let b = book([job("Today", 0), waits, lateWaits, someday, star, theirs, question, done, job("Soon", 3), job("Any"), job("Old", -9)])
        #expect(b.now(days).map(\.title) == ["Texts", "Today"])
        #expect(b.overdue(days).map(\.title) == ["Lease", "Old", "Late"])
        #expect(b.owedToMe.map(\.title) == ["Domain"])
        #expect(b.undated(days).map(\.title) == ["Any"])
        #expect(b.later(days).map(\.title) == ["Soon", "Guitar"])
        #expect(b.questions().map(\.id) == [question.id])
        #expect(book().now(days).isEmpty && book().questions(later: [UUID()]).isEmpty)
    }

    @Test func laterPutsAQuestionLast() {
        let q = (1...3).map { n in with(job("Q\(n)", in: harbor, by: [])) { $0.waitingOn = me; $0.waitingSince = ago(Double(10 - n)) } }
        #expect(book(q).questions(later: [q[0].id]).map(\.id) == [q[1].id, q[2].id, q[0].id])
    }

    @Test func aPersonsPageAndWhenToAsk() {
        let quiet = with(job("Quiet", in: harbor, by: [sam])) { $0.movedAt = ago(5) }
        let working = with(job("Working", 2, in: harbor, by: [sam])) { $0.started = true }
        let old = with(job("Old", in: harbor, by: [sam])) { $0.completedAt = ago(8) }
        let fresh = with(job("Fresh", in: harbor, by: [sam])) { $0.completedAt = ago(1) }
        let owe = with(job("Owe", in: harbor)) { $0.waitingOn = me }, elsewhere = with(job("Else", in: solo)) { $0.waitingOn = me }
        let late = job("Late", -1, in: harbor, by: [sam])
        let b = book([quiet, working, old, fresh, owe, elsewhere, late])
        let page = b.page(of: sam, days)
        #expect(page.open == 3 && page.working == [working] && page.notStarted == [late, quiet])
        #expect(page.iOwe == [owe] && page.done == [fresh])
        #expect(b.shouldAsk(quiet, days) && b.shouldAsk(late, days) && !b.shouldAsk(working, days) && !b.shouldAsk(owe, days))
        let asked = b.applying([.message(item: quiet.id, body: "?")], now: now).job(quiet.id)!
        #expect(!b.shouldAsk(asked, days) && b.wroteToday(asked, days) && b.quiet(asked, days) == nil)
    }

    @Test func aProjectPageHoldsEveryItemOnce() {
        let both = job("Both", in: harbor, by: [me, sam]), his = job("His", in: harbor, by: [sam, kim]), free = job("Free", in: harbor, by: [])
        let stranger = job("Left the team", in: harbor, by: [UUID()]), private_ = job("Private")
        let page = book([both, his, free, stranger, private_]).page(ofProject: harbor.id)
        #expect(page.mine == [both] && page.others.map(\.person.id) == [sam] && page.others[0].jobs == [his])
        #expect(Set(page.nobody.map(\.id)) == [free.id, stranger.id] && page.open == 4)
        let rows = book([both, job("Late", -1, in: harbor)]).projectRows(days)
        #expect(rows.map(\.open) == [2, 0, 0] && rows[0].late == 1 && rows[0].first?.title == "Late" && rows[1].first == nil)
    }

    @Test func searchReadsTitleProjectAndOwner() {
        let a = job("Checkout page", in: harbor, by: [sam]), b = with(job("Checkout texts")) { $0.completedAt = now }
        let all = book([b, a])
        #expect(all.search("checkout") == [a, b])
        #expect(all.search("harbor sam") == [a] && all.search("סם") == [a] && all.search("  ").isEmpty)
        #expect(all.doneLately == [b])
    }

    @Test func nextWeekIsNeverTomorrow() {
        #expect(days.nextWeek == LocalDate("2026-12-27")!)
        #expect(Days(today: LocalDate("2026-12-26")!).nextWeek == LocalDate("2027-01-03")!)
        #expect(Days(today: LocalDate("2026-12-27")!).nextWeek == LocalDate("2027-01-03")!)
        #expect(days.since(ago(-1)) == 0 && days.since(nil) == nil)
    }
}

@Suite("Edits")
struct EditTests {
    @Test func editsShowAtOnceAndUnknownIdsChangeNothing() {
        let a = job("Lease", -2)
        let b = book([a])
        #expect(b.applying([.completeTask(a.id)], now: now).overdue(days).isEmpty)
        #expect(b.applying([.completeTask(a.id), .reopenTask(a.id)], now: now).overdue(days).map(\.id) == [a.id])
        #expect(b.applying([.deleteTask(a.id)], now: now).jobs.isEmpty)
        #expect(b.applying([.completeTask(UUID()), .editItem(id: UUID(), .init(title: "x"))], now: now) == b)
        let id = UUID()
        let added = b.applying([.addItem(id: id, project: harbor.id, title: "New", owners: [sam], due: nil), .addItem(id: id, project: harbor.id, title: "New", owners: [sam], due: nil)], now: now)
        #expect(added.owedToMe.map(\.id) == [id])
    }

    @Test func givingAPrivateTaskSharesItAndKeepsItsWords() {
        let a = with(job("Prices")) { $0.notes = "In euros" }
        let b = book([a])
        var draft = Draft(a)
        draft.due = today
        draft.give(to: sam, in: b, last: office.id)
        #expect(draft.project == office.id && draft.owners == [sam])
        let (edits, id) = draft.edits(from: a, me: me)
        #expect(edits == [.editTask(id: a.id, .init(due: .set(today))), .share(task: a.id, item: id, project: office.id, owners: [sam])])
        let after = b.applying(edits, now: now).job(id)!
        #expect(after.notes == "In euros" && after.projectId == office.id && after.owners == [sam] && after.due == today)
        #expect(b.applying(edits, now: now).job(a.id) == nil)
        // Back to me makes nothing private by itself; "None" does.
        draft.give(to: me, in: b, last: nil)
        #expect(draft.project == office.id)
        draft.move(to: nil, in: b)
        #expect(draft.edits(from: a, me: me).edits == [.editTask(id: a.id, .init(due: .set(today)))])
    }

    @Test func aPersonWithNoSharedProjectCannotGetIt() {
        var draft = Draft(job("X"))
        draft.give(to: UUID(), in: book(), last: nil)
        #expect(draft.project == nil && draft.owners == [me])
    }

    @Test func movingAndTakingBack() {
        let a = with(job("Import", in: harbor, by: [sam])) { $0.canTakeBack = true }
        var draft = Draft(a)
        draft.move(to: solo.id, in: book([a]))
        #expect(draft.owners.isEmpty)
        #expect(draft.edits(from: a, me: me).edits == [.moveItem(id: a.id, project: solo.id), .editItem(id: a.id, .init(owners: []))])
        draft.move(to: nil, in: book([a]))
        let (edits, id) = draft.edits(from: a, me: me)
        #expect(edits == [.takeBack(item: a.id, task: id)])
        let after = book([a]).applying(edits, now: now).job(id)!
        #expect(after.home == .personal && after.owners == [me])
    }

    @Test func handingOverWhatSomeoneWaitsForClearsTheWait() {
        let a = with(job("Texts", in: harbor)) { $0.waitingOn = me; $0.waitingSince = ago(3) }
        var draft = Draft(a)
        draft.give(to: sam, in: book([a]), last: nil)
        #expect(draft.edits(from: a, me: me).edits == [.editItem(id: a.id, .init(owners: [sam], waitingOn: .clear))])
        #expect(Draft(a).edits(from: a, me: me).edits.isEmpty)
        var blank = Draft(a)
        blank.title = "   "
        #expect(blank.edits(from: a, me: me).edits.isEmpty, "an empty title is not kept")
    }

    @Test func requests() throws {
        func body(_ edit: Edit) -> JSONValue? { edit.endpoint.body }
        let id = UUID()
        #expect(body(.editTask(id: id, .init(notes: " ", due: .set(today), important: true)))
            == .object(["notes": .null, "due_date": .date(today), "someday": .bool(false), "priority": .int(3)]))
        #expect(body(.editItem(id: id, .init(title: "A", due: .clear, owners: [sam], waitingOn: .clear)))
            == .object(["name": .string("A"), "due_date": .null, "assignee_ids": .array([.uuid(sam)]), "waiting_on_id": .null]))
        #expect(Edit.logHabit(id: id, day: today, count: 0).endpoint.method == .delete)
        #expect(Edit.answerRequest(id: id, note: nil).endpoint.path.hasSuffix("/approve"))
        #expect(Edit.answerRequest(id: id, note: "No").endpoint.path.hasSuffix("/return"))
    }
}

@Suite("One line")
struct CaptureLineTests {
    private func read(_ text: String) -> CaptureLine { CaptureLine.read(text, book: book(), days: days) }
    private func line(_ title: String, _ person: UUID? = nil, _ project: DeskProject? = nil, _ due: String? = nil) -> CaptureLine {
        var l = CaptureLine()
        l.title = title
        l.person = person
        l.project = project?.id
        l.due = due.flatMap { LocalDate($0) }
        return l
    }

    @Test func english() {
        #expect(read("Buy milk") == line("Buy milk"))
        #expect(read("  ") == line(""))
        #expect(read("Sam send the price list tomorrow in Harbor") == line("Send the price list", sam, harbor, "2026-12-24"))
        #expect(read("fix the header @sam #harbor next week") == line("Fix the header", sam, harbor, "2026-12-27"))
        #expect(read("Sam: call them on Friday") == line("Call them", sam, nil, "2026-12-25"))
        #expect(read("Report by wednesday") == line("Report", nil, nil, "2026-12-30"))
        #expect(read("Party 12 Jan") == line("Party", nil, nil, "2027-01-12"))
        #expect(read("Party 31 feb") == line("Party 31 feb"))
    }

    @Test func hebrew() {
        #expect(read("לסם לשלוח מחירון מחר") == line("לשלוח מחירון", sam, nil, "2026-12-24"))
        #expect(read("להתקשר לעורך הדין ביום ראשון") == line("להתקשר לעורך הדין", nil, nil, "2026-12-27"))
        #expect(read("לסדר את המחסן בשבוע הבא") == line("לסדר את המחסן", nil, nil, "2026-12-27"))
        #expect(read("דוח בHarbor מחרתיים") == line("דוח", nil, harbor, "2026-12-25"))
    }

    @Test func namesInsideASentenceStayAndTheLongestProjectWins() {
        #expect(read("Ask Sam about the trip") == line("Ask Sam about the trip"))
        #expect(read("Same day delivery") == line("Same day delivery"))
        #expect(read("Clean Harbor Office") == line("Clean", nil, office))
        #expect(read("Send Harbor invoice today") == line("Send Harbor invoice", nil, harbor, "2026-12-23"))
        #expect(read("Harbor") == line("Harbor", nil, harbor), "a name alone stays the title")
        #expect(read("Clean #harboroffice") == line("Clean", nil, office))
        #expect(read("Clean #harbor office") .project == harbor.id)
    }
}
