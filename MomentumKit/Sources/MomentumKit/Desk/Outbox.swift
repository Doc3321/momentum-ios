import Foundation

/// What one action of mine changes: a sentence for the bar, and its writes in order.
public struct Action: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var label: String
    public var edits: [Edit]

    public init(id: UUID = UUID(), label: String, edits: [Edit]) {
        self.id = id
        self.label = label
        self.edits = edits
    }

    /// The same for every attempt, so a retried write is applied once.
    public func key(_ index: Int) -> String { "\(id.uuidString.lowercased())-\(index)" }
}

/// Where an action is on its way to the server.
///
/// ```text
/// held --undo--> takenBack
/// held --release--> queued --start--> sending --sent--> delivered
///                     ^                  |--offline--> queued
///                                        |--refused--> dropped
/// ```
public enum DeliveryPhase: String, Codable, CaseIterable, Sendable {
    case held, queued, sending, delivered, takenBack, dropped
}

public enum DeliveryEvent: CaseIterable, Sendable {
    /// Taken back while it was still held: nobody ever saw it.
    case undo
    /// The undo time ended, the next action came, or the app is leaving the screen.
    case release
    case start
    case sent
    /// No usable answer: it stays in line and is tried again.
    case offline
    /// The server said no.
    case refused
}

public enum DeliveryMachine {
    public static func transition(_ from: DeliveryPhase, _ event: DeliveryEvent) -> Step<DeliveryPhase> {
        switch (from, event) {
        case (.held, .undo): .move(.takenBack)
        case (.held, .release): .move(.queued)
        case (.held, .start), (.held, .sent), (.held, .offline), (.held, .refused): .refuse

        case (.queued, .start): .move(.sending)
        case (.queued, .release), (.queued, .offline): .stay
        case (.queued, .undo), (.queued, .sent), (.queued, .refused): .refuse

        case (.sending, .sent): .move(.delivered)
        case (.sending, .offline): .move(.queued)
        case (.sending, .refused): .move(.dropped)
        case (.sending, .start), (.sending, .release): .stay
        case (.sending, .undo): .refuse

        case (.delivered, .sent), (.takenBack, .undo), (.dropped, .refused): .stay
        case (.delivered, _), (.takenBack, _), (.dropped, _): .refuse
        }
    }
}

/// My actions that the server doesn't have yet, in order. Kept on the device, so nothing is lost
/// when the app closes or there is no connection. At most one is held, and it is always the last.
public struct Outbox: Codable, Equatable, Sendable {
    public struct Entry: Codable, Equatable, Identifiable, Sendable {
        public var action: Action
        public var phase: DeliveryPhase
        /// Writes of this action the server already has.
        public var delivered: Int
        public var id: UUID { action.id }

        /// The edits still to show on top of what the server sent.
        public var pending: [Edit] { Array(action.edits.dropFirst(delivered)) }
    }

    public private(set) var entries: [Entry] = []

    public init() {}

    public var held: Entry? { entries.last { $0.phase == .held } }
    /// The next one to send. One at a time, so later edits build on earlier ones.
    public var next: Entry? { entries.first.flatMap { $0.phase == .queued ? $0 : nil } }
    public var isSending: Bool { entries.first?.phase == .sending }
    /// Everything not held: work the server still has to hear about.
    public var unsent: Int { entries.count { $0.phase != .held } }

    /// Adds an action. The one that was held is released first.
    public mutating func add(_ action: Action, held: Bool) {
        guard !action.edits.isEmpty, !entries.contains(where: { $0.id == action.id }) else { return }
        release()
        entries.append(Entry(action: action, phase: held ? .held : .queued, delivered: 0))
    }

    public mutating func release() {
        if let held { _ = apply(.release, to: held.id) }
    }

    /// One write of the action arrived.
    public mutating func arrived(_ id: UUID) {
        guard let i = entries.firstIndex(where: { $0.id == id }), entries[i].phase == .sending else { return }
        entries[i].delivered = min(entries[i].delivered + 1, entries[i].action.edits.count)
    }

    /// Applies an event; a finished entry leaves the box. False when the move is not allowed or changes nothing.
    @discardableResult
    public mutating func apply(_ event: DeliveryEvent, to id: UUID) -> Bool {
        guard let i = entries.firstIndex(where: { $0.id == id }),
              case .move(let next) = DeliveryMachine.transition(entries[i].phase, event) else { return false }
        switch next {
        case .held, .queued, .sending: entries[i].phase = next
        case .delivered, .takenBack, .dropped: entries.remove(at: i)
        }
        return true
    }

    /// After a restart nothing is held or on its way: everything is sent again, in order. Repeats are harmless.
    public static func restored(_ saved: Outbox) -> Outbox {
        var box = saved
        for i in box.entries.indices { box.entries[i].phase = .queued }
        return box
    }
}
