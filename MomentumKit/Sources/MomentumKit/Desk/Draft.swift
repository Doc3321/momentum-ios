import Foundation

/// A task while its sheet is open. Closing the sheet turns the differences into one action.
public struct Draft: Equatable, Sendable {
    public var title: String
    public var notes: String
    public var due: LocalDate?
    public var important: Bool
    public var owners: [UUID]
    public var project: UUID?

    public init(_ job: Job) {
        title = job.title
        notes = job.notes ?? ""
        due = job.due
        important = job.important
        owners = job.owners
        project = job.projectId
    }

    /// Gives it to someone, to me, or to nobody. Another person can only hold it inside a project they are in.
    public mutating func give(to person: UUID?, in book: Book, last: UUID?) {
        owners = person.map { [$0] } ?? []
        guard let person, person != book.me else { return }
        if let project, book.project(project)?.memberIds.contains(person) == true { return }
        project = Draft.home(for: person, in: book, last: last)
        if project == nil { owners = [book.me] }
    }

    /// Puts it in a project, or makes it private. A private task is mine.
    public mutating func move(to id: UUID?, in book: Book) {
        project = id
        guard let id else { owners = [book.me]; return }
        let members = book.project(id)?.memberIds ?? []
        owners.removeAll { !members.contains($0) }
    }

    /// The project a new shared task goes to: the last one used, or the first one that person is in.
    public static func home(for person: UUID, in book: Book, last: UUID?) -> UUID? {
        let fits = book.projects.filter { $0.canWrite && $0.memberIds.contains(person) }
        return (fits.first { $0.id == last } ?? fits.first)?.id
    }

    /// The writes that turn `job` into this draft, and the id it has afterwards.
    public func edits(from job: Job, me: UUID, newId: UUID = UUID()) -> (edits: [Edit], id: UUID) {
        var f = Edit.Fields()
        if let title = trimmedOrNil(title), title != job.title { f.title = String(title.prefix(300)) }
        if trimmedOrNil(notes) != trimmedOrNil(job.notes) { f.notes = notes }
        if due != job.due { f.due = .init(due) }
        if important != job.important { f.important = important }
        switch (job.projectId, project) {
        case (nil, nil):
            return (f.isEmpty ? [] : [.editTask(id: job.id, f)], job.id)
        case (nil, let project?):
            return ((f.isEmpty ? [] : [.editTask(id: job.id, f)]) + [.share(task: job.id, item: newId, project: project, owners: owners)], newId)
        case (_?, nil):
            return ((f.isEmpty ? [] : [.editItem(id: job.id, f)]) + [.takeBack(item: job.id, task: newId)], newId)
        case (let old?, let project?):
            if Set(owners) != Set(job.owners) {
                f.owners = owners
                if job.waitingOn == me, !owners.contains(me) { f.waitingOn = .clear }
            }
            return ((old == project ? [] : [.moveItem(id: job.id, project: project)]) + (f.isEmpty ? [] : [.editItem(id: job.id, f)]), job.id)
        }
    }
}
