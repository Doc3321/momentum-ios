import MomentumKit
import OSLog
import SwiftUI
import UIKit
import WidgetKit

let log = Logger(subsystem: "com.doc3321.momentum", category: "app")

enum AppTab: Hashable {
    case today, tasks, habits, work, capture
}

/// Screens reachable from Today's top-right menu, notifications and deep links.
enum Route: String, Hashable, Identifiable, CaseIterable {
    case morning, evening, focus, concerns, decisions, ventures, journal, settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .morning: "Morning"
        case .evening: "Evening"
        case .focus: "Focus"
        case .concerns: "Concerns"
        case .decisions: "Decisions"
        case .ventures: "Ventures"
        case .journal: "Journal"
        case .settings: "Settings"
        }
    }

    var symbol: String {
        switch self {
        case .morning: "sunrise"
        case .evening: "moon"
        case .focus: "timer"
        case .concerns: "circle.lefthalf.filled"
        case .decisions: "arrow.triangle.branch"
        case .ventures: "briefcase"
        case .journal: "book.closed"
        case .settings: "gearshape"
        }
    }
}

/// App-wide state: the session machine, the API client and navigation.
@MainActor
@Observable
final class AppModel {
    private(set) var session: SessionState = .launching
    private(set) var credentials: Credentials?
    private(set) var client: APIClient?
    var signInError: APIError?

    var selectedTab: AppTab = .today
    var todayPath: [Route] = []
    var showCapture = false
    /// Bumped after a write that other screens show (task completed from Today, capture).
    private(set) var dataVersion = 0

    let store: CredentialStore
    let prefs = AppPreferences()
    let focus = FocusController()

    init(store: CredentialStore = KeychainCredentialStore()) {
        self.store = store
    }

    var user: User? { credentials?.user }
    var timeZone: TimeZone { credentials?.user.timeZone ?? .current }
    var today: LocalDate { LocalDate.today(in: timeZone) }

    // MARK: Session

    @discardableResult
    private func apply(_ event: SessionEvent) -> Bool {
        let step = SessionMachine.transition(session, event)
        switch step {
        case .move(let next):
            session = next
            return true
        case .stay:
            return false
        case .refuse:
            log.warning("session transition refused: from=\(self.session.rawValue, privacy: .public) event=\(event.rawValue, privacy: .public)")
            return false
        }
    }

    func launch() {
        guard session == .launching else { return }
        if let saved = store.load() {
            adopt(saved)
            apply(.restoreFound)
        } else {
            apply(.restoreMissing)
        }
    }

    func signIn(server: String, email: String, password: String) async {
        guard let url = ServerAddress.normalize(server) else {
            signInError = .invalidServerURL
            return
        }
        guard apply(.submit) else { return }
        signInError = nil
        prefs.lastServer = url.absoluteString
        let anonymous = APIClient(baseURL: url, token: { nil }, retry: .none)
        do {
            let login = try await anonymous.send(API.deviceLogin(
                email: email.trimmingCharacters(in: .whitespacesAndNewlines),
                password: password,
                deviceName: UIDevice.current.name
            ))
            let creds = Credentials(serverURL: url, token: login.token, user: login.user)
            do {
                try store.save(creds)
            } catch {
                log.error("keychain save failed")
            }
            adopt(creds)
            apply(.loginSucceeded)
            WidgetCenter.shared.reloadAllTimelines()
        } catch {
            signInError = error == .notFound
                ? .server(status: 404, code: "not_found", message: "This server doesn't support the iPhone app yet.")
                : error
            apply(.loginFailed)
        }
    }

    func signOut() async {
        guard apply(.signOutRequested) else { return }
        // Best effort: the local session ends whatever the server answers.
        if let client {
            _ = try? await client.send(API.deviceLogout())
        }
        clearLocal()
        apply(.signOutFinished)
    }

    /// Any 401 from any screen ends the session.
    func handleUnauthorized() {
        guard session == .signedIn || session == .signingOut else { return }
        clearLocal()
        signInError = .unauthorized
        apply(.unauthorized)
    }

    private func adopt(_ creds: Credentials) {
        credentials = creds
        let store = self.store
        // The Keychain is the source of truth, but if saving failed (e.g. a missing
        // access-group entitlement) this sign-in's token still works for this launch
        // instead of bouncing straight back to the sign-in screen.
        let signedInToken = creds.token
        client = APIClient(
            baseURL: creds.serverURL,
            token: { store.load()?.token ?? signedInToken },
            onUnauthorized: { [weak self] in await self?.handleUnauthorized() }
        )
        focus.attach(self)
    }

    private func clearLocal() {
        store.clear()
        SnapshotCache.clear()
        RitualNotifications.cancelAll()
        focus.detach()
        credentials = nil
        client = nil
        todayPath = []
        selectedTab = .today
        WidgetCenter.shared.reloadAllTimelines()
    }

    // MARK: Writes

    /// Sends a write; on 409 the caller refetches. Returns nil on failure after
    /// surfacing nothing (screens show their own error line).
    func send<T>(_ endpoint: Endpoint<T>, key: String? = nil) async -> Result<T, APIError> {
        guard let client else { return .failure(.unauthorized) }
        do {
            return .success(try await client.send(endpoint, idempotencyKey: key))
        } catch {
            return .failure(error)
        }
    }

    func didChangeData() {
        dataVersion &+= 1
        WidgetCenter.shared.reloadAllTimelines()
    }

    // MARK: Navigation

    func open(_ route: Route) {
        selectedTab = .today
        if todayPath.last != route { todayPath = [route] }
    }

    /// `momentum://morning`, `momentum://focus`, `momentum://capture`, …
    func handle(url: URL) {
        guard url.scheme == "momentum", let host = url.host() else { return }
        if host == "capture" {
            showCapture = true
        } else if host == "today" {
            selectedTab = .today
            todayPath = []
        } else if let route = Route(rawValue: host) {
            open(route)
        }
    }
}

/// A screen's data, driven through `LoadMachine`.
@MainActor
@Observable
final class Loader<Value: LoadableContent & Sendable> {
    private(set) var state: LoadState<Value>
    private let fetch: @MainActor () async throws(APIError) -> Value

    init(cached: Value? = nil, fetch: @escaping @MainActor () async throws(APIError) -> Value) {
        self.fetch = fetch
        self.state = cached.map { .loaded($0) } ?? .idle
    }

    var value: Value? { state.value }

    private func apply(_ event: LoadEvent<Value>) -> Bool {
        switch LoadMachine.transition(state, event) {
        case .move(let next):
            state = next
            return true
        case .stay:
            return false
        case .refuse:
            log.warning("load transition refused for \(String(describing: Value.self), privacy: .public)")
            return false
        }
    }

    func load() async {
        guard apply(.start) else { return }
        do {
            let value = try await fetch()
            _ = apply(.received(value))
        } catch {
            _ = apply(.failed(error))
        }
    }

    /// Local edit of the shown content (optimistic update); the phase is unchanged.
    func mutate(_ change: (inout Value) -> Void) {
        switch state {
        case .loaded(var value):
            change(&value)
            state = value.isEmptyContent ? .empty : .loaded(value)
        case .loading(var previous?):
            change(&previous)
            state = .loading(previous: previous)
        case .failed(let error, var previous?):
            change(&previous)
            state = .failed(error, previous: previous)
        case .idle, .empty, .loading(previous: nil), .failed(_, previous: nil):
            break
        }
    }

    func reset() {
        _ = apply(.reset)
    }
}

extension AppModel {
    /// A loader whose fetch uses the current client.
    func loader<Value: LoadableContent & Sendable>(cached: Value? = nil, _ endpoint: @escaping @MainActor () -> Endpoint<Value>) -> Loader<Value> {
        Loader(cached: cached) { [weak self] () async throws(APIError) -> Value in
            guard let client = self?.client else { throw .unauthorized }
            return try await client.send(endpoint())
        }
    }
}
