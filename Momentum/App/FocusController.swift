#if !targetEnvironment(macCatalyst)
import ActivityKit
#endif
import Foundation
import MomentumKit
import WidgetKit

/// The focus session, shared by the Focus screen, Today and the Live Activity.
/// Every move goes through `FocusMachine`; the server stays the source of truth
/// (timestamps are Postgres `now()`), so after each write the app adopts the
/// session the server returns.
@MainActor
@Observable
final class FocusController {
    private(set) var session: FocusSession?
    private(set) var phase: FocusPhase = .idle
    private(set) var skew: TimeInterval = 0
    private(set) var error: APIError?
    private(set) var isBusy = false
    /// The last finished session, shown until the next start.
    private(set) var finished: FocusSession?

    private weak var app: AppModel?

    func attach(_ app: AppModel) { self.app = app }

    func detach() {
        session = nil
        phase = .idle
        finished = nil
        error = nil
        Task { await FocusActivity.endAll() }
    }

    func remaining(at now: Date) -> Int {
        guard let session else { return 0 }
        return FocusClock.remaining(session, deviceNow: now, skew: skew)
    }

    func refresh() async {
        guard let client = app?.client else { return }
        do {
            let current = try await client.send(API.currentFocus())
            skew = FocusClock.skew(serverNow: current.serverNow, deviceNow: Date())
            adopt(current.session)
            error = nil
        } catch {
            if error != .unauthorized { self.error = error }
        }
    }

    func start(minutes: Int, kind: FocusKind = .pomodoro, intention: String?, taskId: UUID? = nil) async {
        await perform(.start) { (client: APIClient) async throws(APIError) -> FocusSession in
            try await client.send(API.startFocus(id: UUID(), kind: kind, minutes: minutes, taskId: taskId, intention: intention))
        }
    }

    func send(_ event: FocusEvent) async {
        guard let id = session?.id else { return }
        let from = phase
        switch FocusMachine.transition(from, event) {
        case .refuse:
            log.warning("focus transition refused: from=\(from.rawValue, privacy: .public) event=\(event.rawValue, privacy: .public)")
            return
        case .stay:
            return
        case .move(let next):
            guard let effect = FocusMachine.effect(from: from, event: event) else {
                phase = next
                return
            }
            await perform(event) { (client: APIClient) async throws(APIError) -> FocusSession in
                switch effect {
                case .pause: return try await client.send(API.pauseFocus(id))
                case .resume: return try await client.send(API.resumeFocus(id))
                case .complete: return try await client.send(API.completeFocus(id))
                case .abandon: return try await client.send(API.abandonFocus(id))
                case .start: throw APIError.conflict(code: "conflict", message: "A focus session is already running.")
                }
            }
            // The prompt is a client-only phase layered on a paused session.
            if event == .requestAbandon, error == nil { phase = .confirmingAbandon }
        }
    }

    private func perform(_ event: FocusEvent, _ call: @MainActor (APIClient) async throws(APIError) -> FocusSession) async {
        guard let client = app?.client, !isBusy else { return }
        if case .refuse = FocusMachine.transition(phase, event) {
            log.warning("focus transition refused: from=\(self.phase.rawValue, privacy: .public) event=\(event.rawValue, privacy: .public)")
            return
        }
        isBusy = true
        defer { isBusy = false }
        do {
            let updated = try await call(client)
            if let now = updated.serverNow { skew = FocusClock.skew(serverNow: now, deviceNow: Date()) }
            adopt(updated)
            error = nil
            app?.didChangeData()
        } catch {
            // 409: the session moved elsewhere (another device, expiry). Show the server's state.
            if case .conflict = error { await refresh() } else if error != .unauthorized { self.error = error }
        }
    }

    private func adopt(_ newSession: FocusSession?) {
        let newPhase = FocusPhase.of(newSession)
        if newPhase.isLive {
            session = newSession
            phase = newPhase
            finished = nil
        } else {
            if let newSession, newSession.status != .active { finished = newSession }
            session = nil
            phase = newSession == nil ? .idle : newPhase
        }
        Task { await FocusActivity.sync(session: session, skew: skew) }
        WidgetCenter.shared.reloadAllTimelines()
    }
}

#if targetEnvironment(macCatalyst)
/// The Mac has no Live Activities: the timer is in the window.
enum FocusActivity {
    static func sync(session: FocusSession?, skew: TimeInterval) async {}
    static func endAll() async {}
}
#else
/// Starts, updates and ends the focus Live Activity from the server session.
enum FocusActivity {
    static func sync(session: FocusSession?, skew: TimeInterval) async {
        let running = Activity<FocusActivityAttributes>.activities
        guard let session, session.status == .active else {
            await endAll()
            return
        }
        let now = Date()
        let remaining = FocusClock.remaining(session, deviceNow: now, skew: skew)
        let state = FocusActivityAttributes.ContentState(
            phase: session.pausedAt == nil ? .running : .paused,
            endsAt: FocusClock.endDate(session, deviceNow: now, skew: skew),
            remainingSeconds: remaining,
            plannedMinutes: session.plannedMinutes
        )
        let stale = now.addingTimeInterval(TimeInterval(max(remaining, 60) + 15 * 60))
        let content = ActivityContent(state: state, staleDate: stale)
        let id = session.id.uuidString
        for activity in running where activity.attributes.sessionId != id {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
        if let current = running.first(where: { $0.attributes.sessionId == id }) {
            await current.update(content)
        } else if ActivityAuthorizationInfo().areActivitiesEnabled {
            do {
                _ = try Activity.request(attributes: FocusActivityAttributes(sessionId: id, title: session.title), content: content)
            } catch {
                log.error("live activity request failed")
            }
        }
    }

    static func endAll() async {
        for activity in Activity<FocusActivityAttributes>.activities {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
    }
}
#endif
