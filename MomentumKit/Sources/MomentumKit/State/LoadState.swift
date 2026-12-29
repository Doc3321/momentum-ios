/// Content that can be "empty" (a first-time user, zero rows), which the
/// screen shows as one sentence plus its one action instead of a blank list.
public protocol LoadableContent: Equatable {
    var isEmptyContent: Bool { get }
}

extension Array: LoadableContent where Element: Equatable {
    public var isEmptyContent: Bool { isEmpty }
}

/// A screen's data lifecycle: idle → loading → loaded | empty | failed.
///
/// `loading` and `failed` keep the previous value so a refresh or an offline
/// error never blanks content the user was reading.
public enum LoadState<Value: LoadableContent>: Equatable {
    case idle
    case loading(previous: Value?)
    case loaded(Value)
    case empty
    case failed(APIError, previous: Value?)

    /// What to render, whatever the phase.
    public var value: Value? {
        switch self {
        case .idle, .empty: nil
        case .loading(let previous): previous
        case .loaded(let value): value
        case .failed(_, let previous): previous
        }
    }

    public var isLoading: Bool {
        if case .loading = self { return true }
        return false
    }

    public var error: APIError? {
        if case .failed(let error, _) = self { return error }
        return nil
    }

    /// True when the server answered 404: the feature is not deployed there yet.
    public var isUnavailable: Bool { error == .notFound }
}

public enum LoadEvent<Value: LoadableContent>: Equatable {
    case start
    case received(Value)
    case failed(APIError)
    /// Sign-out or account switch: forget everything.
    case reset
}

public enum LoadMachine {
    public static func transition<Value: LoadableContent & Sendable>(_ from: LoadState<Value>, _ event: LoadEvent<Value>) -> Step<LoadState<Value>> {
        switch (from, event) {
        case (.idle, .start): return .move(.loading(previous: nil))
        case (.idle, .received), (.idle, .failed): return .refuse
        case (.idle, .reset): return .stay

        // A second "start" while a request is in flight is a double tap: no second request.
        case (.loading, .start): return .stay
        case (.loading, .received(let value)): return .move(value.isEmptyContent ? .empty : .loaded(value))
        case (.loading(let previous), .failed(let error)): return .move(.failed(error, previous: previous))
        case (.loading, .reset): return .move(.idle)

        case (.loaded(let value), .start): return .move(.loading(previous: value))
        case (.loaded, .received), (.loaded, .failed): return .refuse
        case (.loaded, .reset): return .move(.idle)

        case (.empty, .start): return .move(.loading(previous: nil))
        case (.empty, .received), (.empty, .failed): return .refuse
        case (.empty, .reset): return .move(.idle)

        case (.failed(_, let previous), .start): return .move(.loading(previous: previous))
        case (.failed, .received), (.failed, .failed): return .refuse
        case (.failed, .reset): return .move(.idle)
        }
    }
}

/// A generic "submit a form" lifecycle (save plan, quick add, create decision).
public enum SubmitState: Equatable, Sendable {
    case editing
    case submitting
    case succeeded
    case failed(APIError)
}

public enum SubmitEvent: Equatable, Sendable {
    case submit
    case succeeded
    case failed(APIError)
    case edit
}

public enum SubmitMachine {
    public static func transition(_ from: SubmitState, _ event: SubmitEvent) -> Step<SubmitState> {
        switch (from, event) {
        case (.editing, .submit): return .move(.submitting)
        case (.editing, .edit): return .stay
        case (.editing, .succeeded), (.editing, .failed): return .refuse

        case (.submitting, .submit): return .stay
        case (.submitting, .succeeded): return .move(.succeeded)
        case (.submitting, .failed(let error)): return .move(.failed(error))
        case (.submitting, .edit): return .refuse

        case (.succeeded, .submit), (.succeeded, .succeeded): return .stay
        case (.succeeded, .failed): return .refuse
        case (.succeeded, .edit): return .move(.editing)

        case (.failed, .submit): return .move(.submitting)
        case (.failed, .edit): return .move(.editing)
        case (.failed, .succeeded), (.failed, .failed): return .refuse
        }
    }
}

extension LoadState: Sendable where Value: Sendable {}
extension LoadEvent: Sendable where Value: Sendable {}
