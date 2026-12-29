/// Client mirror of the server's concern rules (dichotomy of control):
///
/// ```
/// open --act--> acted          (control must be mine | partly, else 422)
/// open --release--> released   (control must be not_mine | partly, else 422)
/// acted | released --reopen--> open
/// ```
/// Replays are no-ops; `acted --release-->` and `released --act-->` are 409
/// (reopen first). The app only offers legal actions and never sends a request
/// it knows the server will refuse.
public enum ConcernAction: String, Equatable, Sendable, CaseIterable {
    case act, release, reopen
}

public enum ConcernStep: Equatable, Sendable {
    case move(ConcernStatus)
    case stay
    /// 409: the concern is resolved the other way; reopen first.
    case conflict
    /// 422: the control sorting does not allow this action.
    case invalid
}

public enum ConcernMachine {
    public static func transition(_ status: ConcernStatus, _ action: ConcernAction, control: ConcernControl?) -> ConcernStep {
        switch (status, action) {
        case (.open, .act):
            switch control {
            case .mine, .partly: return .move(.acted)
            case .notMine, nil: return .invalid
            }
        case (.open, .release):
            switch control {
            case .notMine, .partly: return .move(.released)
            case .mine, nil: return .invalid
            }
        case (.open, .reopen): return .stay
        case (.acted, .act): return .stay
        case (.acted, .release): return .conflict
        case (.acted, .reopen): return .move(.open)
        case (.released, .release): return .stay
        case (.released, .act): return .conflict
        case (.released, .reopen): return .move(.open)
        }
    }

    /// The actions to show for a concern (only moves the server will accept).
    public static func available(_ status: ConcernStatus, control: ConcernControl?) -> [ConcernAction] {
        ConcernAction.allCases.filter {
            if case .move = transition(status, $0, control: control) { return true }
            return false
        }
    }
}
