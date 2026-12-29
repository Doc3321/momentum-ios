import MomentumKit
import SwiftUI
import UIKit
import WidgetKit

/// The lists behind Today, the partner's page and Projects. My edits show at once; each action is held
/// for a few seconds with Undo, then sent in order. What isn't sent yet is kept on the device.
@MainActor
@Observable
final class DeskModel {
    #if DEBUG
    /// Longer on sample data: a slow build machine needs more than six seconds to find the Undo button.
    static let undoTime: Duration = .seconds(Demo.isOn ? 25 : 6)
    #else
    static let undoTime: Duration = .seconds(6)
    #endif

    /// What the server has, and the same with my unsent edits on top.
    private var base: Book?
    private(set) var book: Book?
    private(set) var outbox = Outbox()
    /// The last read failed. The lists stay as they were.
    private(set) var error: APIError?
    /// One sentence about something that couldn't be saved.
    private(set) var notice: String?
    /// Questions put off with "Later", in order.
    private(set) var later: [UUID] = []

    private weak var app: AppModel?
    private var store: DeskStore?
    private var holdTimer: Task<Void, Never>?
    private var noticeTimer: Task<Void, Never>?
    private var pump: Task<Void, Never>?
    private var reading: Task<Void, Never>?
    /// Changes with every write that arrived, so an answer read meanwhile is known to be old.
    private var version = 0
    /// Sample data: my edits are kept on this side only, so the lists are read once.
    private var sample = false
    private var chosenPartner: UUID?
    private var background = UIBackgroundTaskIdentifier.invalid

    // MARK: Session

    func attach(_ app: AppModel, demo: Bool) {
        detach()
        self.app = app
        sample = demo
        chosenPartner = app.prefs.partner
        guard let user = app.user?.id else { return }
        if !demo {
            let store = DeskStore(user: user)
            self.store = store
            base = store.loadBook()
            outbox = store.loadOutbox()
        }
        show()
        sendWaiting()
    }

    /// The session ended. `forget` also removes what is kept on this device.
    func detach(forget: Bool = false) {
        holdTimer?.cancel()
        noticeTimer?.cancel()
        pump?.cancel()
        reading?.cancel()
        pump = nil
        reading = nil
        if forget { store?.clear() } else { store?.clearBook() }
        store = nil
        base = nil
        book = nil
        outbox = Outbox()
        error = nil
        notice = nil
        later = []
    }

    var days: Days {
        Days(today: app?.today ?? .today(in: .current), timeZone: app?.timeZone ?? .current, weekStart: app?.user?.weekStart ?? 0)
    }

    /// The person whose page is the second tab.
    var partner: DeskPerson? {
        guard let book else { return nil }
        return book.person(chosenPartner) ?? book.people.first
    }

    func choosePartner(_ id: UUID) {
        app?.prefs.partner = id
        chosenPartner = id
    }

    /// What I call someone. Empty: the name they gave themselves.
    func rename(_ person: DeskPerson, _ name: String) async -> APIError? {
        guard let app else { return nil }
        if case .failure(let error) = await app.send(API.namePerson(person.id, trimmedOrNil(name))) { return error }
        version &+= 1
        await refresh()
        return nil
    }

    func canEdit(_ job: Job) -> Bool { job.projectId.map { book?.project($0)?.canWrite ?? false } ?? true }

    /// Messages written here that the server doesn't have yet.
    func unsentMessages(_ item: UUID) -> [String] {
        outbox.entries.flatMap(\.pending).compactMap { if case .message(item, let body) = $0 { body } else { nil } }
    }

    // MARK: Actions

    /// Shows the edits now. With a label they wait for Undo; without one they are sent right away.
    func act(_ label: String?, _ edits: [Edit]) {
        guard !edits.isEmpty else { return }
        clearNotice()
        outbox.add(Action(label: label ?? "", edits: edits), held: label != nil)
        changed()
        holdTimer?.cancel()
        if label != nil {
            holdTimer = Task { [weak self] in
                try? await Task.sleep(for: Self.undoTime)
                guard !Task.isCancelled else { return }
                self?.releaseHeld()
            }
        }
        sendWaiting()
    }

    func undo() {
        guard let held = outbox.held else { return }
        holdTimer?.cancel()
        outbox.apply(.undo, to: held.id)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        changed()
    }

    private func releaseHeld() {
        holdTimer?.cancel()
        guard outbox.held != nil else { return }
        outbox.release()
        changed()
        sendWaiting()
    }

    /// The app is leaving the screen: a held action goes out now.
    func flush() async {
        releaseHeld()
        guard let pump else { return }
        endBackground()
        background = UIApplication.shared.beginBackgroundTask(withName: "desk") { [weak self] in self?.endBackground() }
        await pump.value
        endBackground()
    }

    private func endBackground() {
        guard background != .invalid else { return }
        UIApplication.shared.endBackgroundTask(background)
        background = .invalid
    }

    func complete(_ job: Job) { act("Done", [job.projectId == nil ? .completeTask(job.id) : .completeItem(job.id)]) }
    func reopen(_ job: Job) { act("Open again", [job.projectId == nil ? .reopenTask(job.id) : .reopenItem(job.id, status: job.statusId)]) }

    static func setDue(_ job: Job, _ due: LocalDate?) -> Edit {
        job.projectId == nil ? .editTask(id: job.id, .init(due: .init(due))) : .editItem(id: job.id, .init(due: .init(due)))
    }

    func move(_ job: Job, to due: LocalDate?) {
        act(due.map { "Moved to \(DeskText.when($0, days, inSentence: true))" } ?? "Date removed", [Self.setDue(job, due)])
    }

    func ask(_ job: Job) {
        let name = job.owners.compactMap { book?.person($0) }.first?.inSentence
        act(name.map { "Asked \($0) where it stands" } ?? "Asked where it stands", [.message(item: job.id, body: "Where does this stand?")])
    }

    func toggle(_ habit: Habit) {
        let done = habit.isDoneToday
        act("\(habit.name), \(done ? "not done" : "done today")", [.logHabit(id: habit.id, day: days.today, count: done ? 0 : max(habit.targetCount, 1))])
    }

    /// Yes, or back with a note. Whoever asked hears it from the item itself.
    func answer(_ question: Question, note: String?) {
        let label = note == nil ? "Approved" : "Returned with your note"
        switch question {
        case .request(let request): act(label, [.answerRequest(id: request.id, note: note)])
        case .item(let job):
            let next = note == nil || job.createdBy == app?.user?.id ? nil : job.createdBy
            act(label, [.message(item: job.id, body: note ?? "Approved."), .editItem(id: job.id, .init(waitingOn: .init(next)))])
        }
    }

    func postpone(_ question: Question) {
        later.removeAll { $0 == question.id }
        later.append(question.id)
    }

    // MARK: Sending

    private func changed() {
        store?.save(outbox)
        show()
    }

    private func show() {
        guard let base else { book = nil; return }
        book = base.applying(outbox.entries.flatMap(\.pending), now: Date())
    }

    private func sendWaiting() {
        guard pump == nil, outbox.next != nil else { return }
        pump = Task { [weak self] in
            let sent = await self?.drain() ?? false
            guard let self, !Task.isCancelled else { return }
            pump = nil
            if sent {
                WidgetCenter.shared.reloadAllTimelines()
                await refresh()
            }
            // Something may have been added while the last one was on its way.
            if outbox.next != nil, error == nil { sendWaiting() }
        }
    }

    /// Sends everything in line, one write at a time. True when the lists should be read again.
    private func drain() async -> Bool {
        var arrived = false
        while !Task.isCancelled, let entry = outbox.next, let client = app?.client {
            outbox.apply(.start, to: entry.id)
            var failure: APIError?
            for (offset, edit) in entry.pending.enumerated() {
                do {
                    try await client.send(edit.endpoint, idempotencyKey: entry.action.key(entry.delivered + offset))
                } catch APIError.notFound where edit.isRemoval {
                    // Already gone: that is what was asked for.
                } catch {
                    failure = error
                    break
                }
                guard !Task.isCancelled else { return false }
                base?.apply(edit, now: Date())
                outbox.arrived(entry.id)
                version &+= 1
                arrived = true
                changed()
            }
            guard !Task.isCancelled else { return false }
            switch failure {
            case nil:
                outbox.apply(.sent, to: entry.id)
                error = nil
            case let failure? where failure.isRetryable || failure == .unauthorized:
                outbox.apply(.offline, to: entry.id)
                error = failure
                changed()
                return arrived
            case let failure?:
                outbox.apply(.refused, to: entry.id)
                log.warning("an edit was refused")
                tell("Not saved. \(failure.userMessage)")
                arrived = true
            }
            changed()
        }
        return arrived
    }

    private func tell(_ text: String) {
        notice = text
        noticeTimer?.cancel()
        noticeTimer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            guard !Task.isCancelled else { return }
            self?.notice = nil
        }
    }

    func clearNotice() {
        noticeTimer?.cancel()
        notice = nil
    }

    // MARK: Reading

    /// Reads everything again. Calls that come while one is running share its answer.
    func refresh() async {
        if let reading { return await reading.value }
        let task = Task { await read() }
        reading = task
        await task.value
        reading = nil
        // A connection that is back also sends what was waiting.
        if error == nil { sendWaiting() }
    }

    private func read() async {
        guard let client = app?.client, let me = app?.user?.id, !(sample && base != nil) else { return }
        // An answer that is older than a write of mine is thrown away and read again.
        for _ in 0..<4 {
            let started = version
            async let open = client.result(API.tasks(.open, limit: 500))
            async let done = client.result(API.tasks(.completed, limit: 30))
            async let desk = client.result(API.desk())
            async let habits = client.result(API.habits())
            async let requests = client.result(API.workRequests())
            let (o, d, w, h, r) = await (open, done, desk, habits, requests)
            guard !Task.isCancelled, app?.user?.id == me else { return }
            guard started == version, !outbox.isSending else {
                if outbox.isSending { try? await Task.sleep(for: .milliseconds(300)) }
                continue
            }
            do {
                let next = Book(me: me, open: try o.get(), done: (try? d.get()) ?? [], desk: try w.get(),
                                habits: (try? h.get()) ?? base?.habits ?? [], requests: (try? r.get()) ?? base?.requests ?? [])
                base = next
                error = nil
                store?.save(next)
                later.removeAll { id in !next.questions().contains { $0.id == id } }
                show()
            } catch {
                if error != .unauthorized { self.error = error }
            }
            return
        }
    }
}

private extension Edit {
    var isRemoval: Bool {
        switch self {
        case .deleteTask, .deleteItem: true
        default: false
        }
    }
}

/// The words the lists use for days.
@MainActor
enum DeskText {
    static func count(_ days: Int) -> String { days == 1 ? "1 day" : "\(days) days" }

    static func short(_ date: LocalDate) -> String {
        date.start(in: .current).formatted(.dateTime.day().month(.abbreviated))
    }

    static func weekday(_ date: LocalDate) -> String { date.start(in: .current).formatted(.dateTime.weekday(.wide)) }

    /// "Today", "Tomorrow", a weekday within the week, else "12 Jan".
    static func when(_ date: LocalDate?, _ days: Days, inSentence: Bool = false) -> String {
        guard let date else { return inSentence ? "no date" : "No date" }
        switch days.today.days(until: date) {
        case 0: return inSentence ? "today" : "Today"
        case 1: return inSentence ? "tomorrow" : "Tomorrow"
        case -1: return inSentence ? "yesterday" : "Yesterday"
        case 2...6: return weekday(date)
        default: return short(date)
        }
    }

    static func ago(_ n: Int) -> String { n == 0 ? "today" : "\(count(n)) ago" }
}
