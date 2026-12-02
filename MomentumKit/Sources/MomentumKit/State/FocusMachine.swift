import Foundation

/// The Focus screen's state: the server's session phases (`running`/`paused`
/// are both `status = active`, told apart by `paused_at`), plus `idle` (no
/// session) and `confirmingAbandon` — the pause-before-abandon prompt
/// ("Is this impression true?", Epictetus, *Enchiridion* 1.5).
public enum FocusPhase: String, Equatable, Sendable, CaseIterable {
    case idle, running, paused, confirmingAbandon, completed, abandoned, expired

    public static func of(_ session: FocusSession?) -> FocusPhase {
        guard let session else { return .idle }
        switch session.status {
        case .active: return session.pausedAt == nil ? .running : .paused
        case .completed: return .completed
        case .abandoned: return .abandoned
        case .expired: return .expired
        }
    }

    public var isLive: Bool { self == .running || self == .paused || self == .confirmingAbandon }
}

public enum FocusEvent: String, Equatable, Sendable, CaseIterable {
    case start, pause, resume, requestAbandon, abandon, complete, expire
}

/// What the app must ask the server to do for a move (`nil` = nothing).
public enum FocusEffect: Equatable, Sendable {
    case start, pause, resume, abandon, complete
}

public enum FocusMachine {
    /// Mirrors the server's `focus::transition`; a session that ended cannot be
    /// paused, resumed or finished a second way. A new session starts only from
    /// `idle` or an ended phase.
    public static func transition(_ from: FocusPhase, _ event: FocusEvent) -> Step<FocusPhase> {
        switch (from, event) {
        case (.idle, .start), (.completed, .start), (.abandoned, .start), (.expired, .start): return .move(.running)
        case (.running, .start), (.paused, .start), (.confirmingAbandon, .start): return .refuse

        case (.running, .pause): return .move(.paused)
        case (.paused, .pause), (.confirmingAbandon, .pause): return .stay
        case (.idle, .pause), (.completed, .pause), (.abandoned, .pause), (.expired, .pause): return .refuse

        case (.paused, .resume), (.confirmingAbandon, .resume): return .move(.running)
        case (.running, .resume): return .stay
        case (.idle, .resume), (.completed, .resume), (.abandoned, .resume), (.expired, .resume): return .refuse

        // Tapping "Abandon" first pauses the clock and asks.
        case (.running, .requestAbandon), (.paused, .requestAbandon): return .move(.confirmingAbandon)
        case (.confirmingAbandon, .requestAbandon): return .stay
        case (.idle, .requestAbandon), (.completed, .requestAbandon), (.abandoned, .requestAbandon), (.expired, .requestAbandon):
            return .refuse

        case (.running, .abandon), (.paused, .abandon), (.confirmingAbandon, .abandon): return .move(.abandoned)
        case (.abandoned, .abandon): return .stay
        case (.idle, .abandon), (.completed, .abandon), (.expired, .abandon): return .refuse

        case (.running, .complete), (.paused, .complete), (.confirmingAbandon, .complete): return .move(.completed)
        case (.completed, .complete): return .stay
        case (.idle, .complete), (.abandoned, .complete), (.expired, .complete): return .refuse

        case (.running, .expire), (.paused, .expire), (.confirmingAbandon, .expire): return .move(.expired)
        case (.expired, .expire): return .stay
        case (.idle, .expire), (.completed, .expire), (.abandoned, .expire): return .refuse
        }
    }

    /// The server call a legal move needs. Entering the abandon prompt from
    /// `running` pauses the session so the clock stops while the user decides.
    public static func effect(from: FocusPhase, event: FocusEvent) -> FocusEffect? {
        guard case .move = transition(from, event) else { return nil }
        switch event {
        case .start: return .start
        case .pause: return .pause
        case .resume: return .resume
        case .requestAbandon: return from == .running ? .pause : nil
        case .abandon: return .abandon
        case .complete: return .complete
        case .expire: return nil
        }
    }
}

/// Countdown arithmetic from server timestamps, corrected for the device clock's skew.
public enum FocusClock {
    /// Seconds the device clock is behind the server (`serverNow - deviceNow` at fetch time).
    public static func skew(serverNow: Date?, deviceNow: Date) -> TimeInterval {
        guard let serverNow else { return 0 }
        return serverNow.timeIntervalSince(deviceNow)
    }

    public static func elapsed(_ s: FocusSession, deviceNow: Date, skew: TimeInterval) -> Int {
        let now = deviceNow.addingTimeInterval(skew)
        let until = s.endedAt ?? s.pausedAt ?? now
        return max(0, Int(until.timeIntervalSince(s.startedAt).rounded(.down)) - s.pausedSeconds)
    }

    public static func remaining(_ s: FocusSession, deviceNow: Date, skew: TimeInterval) -> Int {
        max(0, s.plannedMinutes * 60 - elapsed(s, deviceNow: deviceNow, skew: skew))
    }

    /// When the countdown hits zero on the device clock, while running.
    public static func endDate(_ s: FocusSession, deviceNow: Date, skew: TimeInterval) -> Date? {
        guard s.status == .active, s.pausedAt == nil else { return nil }
        return deviceNow.addingTimeInterval(TimeInterval(remaining(s, deviceNow: deviceNow, skew: skew)))
    }

    /// `mm:ss`, or `h:mm:ss` past an hour.
    public static func format(_ seconds: Int) -> String {
        let s = max(0, seconds)
        let h = s / 3600, m = (s % 3600) / 60, sec = s % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%02d:%02d", m, sec)
    }
}
