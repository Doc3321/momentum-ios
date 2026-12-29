import Foundation

/// What the user answered to something that waits on them.
public struct Answer: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case approve
        case giveBack(note: String)
    }

    public var item: WaitingItem
    public var kind: Kind
    /// Fixed when the answer is given, so retries of its two writes are applied once.
    public var updateKey: String
    public var clearKey: String

    public init(item: WaitingItem, kind: Kind, updateKey: String = UUID().uuidString, clearKey: String = UUID().uuidString) {
        self.item = item
        self.kind = kind
        self.updateKey = updateKey
        self.clearKey = clearKey
    }

    /// The update written on the item, so everyone on the board sees the answer.
    public var updateBody: String {
        switch kind {
        case .approve: "Approved."
        case .giveBack(let note): note
        }
    }

    /// Who the item waits on after the answer. Approved: nobody. Returned: whoever asked,
    /// unless that is the person answering or is unknown.
    public func nextWaitingOn(createdBy: UUID?, me: UUID?) -> UUID? {
        switch kind {
        case .approve: nil
        case .giveBack: createdBy == me ? nil : createdBy
        }
    }
}

/// An answer is held for a few seconds before it is sent, so nobody ever acts on one
/// that was taken back: idle → held → sending → idle | failed.
public enum AnswerState: Equatable, Sendable {
    case idle
    case held(Answer)
    case sending(Answer)
    case failed(Answer, APIError)

    public var answer: Answer? {
        switch self {
        case .idle: nil
        case .held(let a), .sending(let a), .failed(let a, _): a
        }
    }

    /// A new answer can be given now (a held one is sent first).
    public var acceptsAnswer: Bool {
        switch self {
        case .idle, .held: true
        case .sending, .failed: false
        }
    }
}

public enum AnswerEvent: Equatable, Sendable {
    case choose(Answer)
    /// Take the answer back (before it is sent, or after it failed).
    case undo
    /// The undo window ended, the app is leaving the screen, or the next answer was given.
    case windowEnded
    case sent
    case failed(APIError)
    case retry
}

public enum AnswerMachine {
    public static func transition(_ from: AnswerState, _ event: AnswerEvent) -> Step<AnswerState> {
        switch (from, event) {
        case (.idle, .choose(let answer)): return .move(.held(answer))
        case (.idle, .undo), (.idle, .windowEnded): return .stay
        case (.idle, .sent), (.idle, .failed), (.idle, .retry): return .refuse

        // A double tap on the same card is a replay; another card must wait for this one to be sent.
        case (.held(let held), .choose(let answer)): return held.item.id == answer.item.id ? .stay : .refuse
        case (.held, .undo): return .move(.idle)
        case (.held(let answer), .windowEnded): return .move(.sending(answer))
        case (.held, .sent), (.held, .failed), (.held, .retry): return .refuse

        case (.sending(let sending), .choose(let answer)): return sending.item.id == answer.item.id ? .stay : .refuse
        case (.sending, .undo): return .refuse
        case (.sending, .windowEnded), (.sending, .retry): return .stay
        case (.sending, .sent): return .move(.idle)
        case (.sending(let answer), .failed(let error)): return .move(.failed(answer, error))

        case (.failed(let answer, _), .retry): return .move(.sending(answer))
        case (.failed, .undo): return .move(.idle)
        case (.failed, .windowEnded), (.failed, .failed): return .stay
        case (.failed, .choose), (.failed, .sent): return .refuse
        }
    }
}

public enum DecisionQueue {
    /// What still needs an answer: longest wait first (the server's order), the one being
    /// answered hidden, and "later" ones moved to the end in the order they were postponed.
    public static func order(_ items: [WaitingItem], answering: UUID?, later: [UUID]) -> [WaitingItem] {
        let open = items.filter { $0.id != answering }
        let first = open.filter { !later.contains($0.id) }
        let last = later.compactMap { id in open.first { $0.id == id } }
        return first + last
    }
}

public enum VentureMatcher {
    /// The venture named in a sentence, by its full name or its first word (3+ letters),
    /// whole words only. The longest match wins; nothing matched is nil.
    public static func match(_ text: String, in ventures: [Venture]) -> Venture? {
        let words = tokens(text)
        guard !words.isEmpty else { return nil }
        var best: (venture: Venture, length: Int)?
        for venture in ventures where venture.status != .done {
            let name = tokens(venture.name)
            guard let first = name.first else { continue }
            let length: Int
            if contains(words, name) { length = name.joined().count + 100 }
            else if first.count >= 3, words.contains(first) { length = first.count }
            else { continue }
            if length > (best?.length ?? 0) { best = (venture, length) }
        }
        return best?.venture
    }

    private static func tokens(_ text: String) -> [String] {
        text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    private static func contains(_ words: [String], _ name: [String]) -> Bool {
        guard name.count <= words.count else { return false }
        return (0...(words.count - name.count)).contains { Array(words[$0..<($0 + name.count)]) == name }
    }
}
