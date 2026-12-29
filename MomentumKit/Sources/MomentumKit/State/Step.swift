/// The outcome of applying an event to a state machine.
///
/// - `move`: a legal transition; run its side effect and adopt the new state.
/// - `stay`: a replay of the event that produced the current state (double tap,
///   retry); nothing changes and the caller treats it as success.
/// - `refuse`: illegal from this state; the caller logs it and does nothing.
public enum Step<State: Equatable & Sendable>: Equatable, Sendable {
    case move(State)
    case stay
    case refuse

    /// The state after applying this step to `current`.
    public func applied(to current: State) -> State {
        if case .move(let next) = self { return next }
        return current
    }
}
