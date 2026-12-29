import MomentumKit
import OSLog
import SwiftUI
import UIKit
import WidgetKit

let log = Logger(subsystem: "com.doc3321.momentum", category: "app")

enum AppTab: Hashable {
    case today, person, projects
}

/// Screens that aren't part of every day: reached from Search, notifications and links. In the order Search shows them.
enum Route: String, Hashable, Identifiable, CaseIterable {
    case habits, morning, evening, focus, journal, concerns, decisions, ventures, tasks, boards, settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .habits: "Habits"
        case .tasks: "Private tasks"
        case .boards: "Boards and meeting notes"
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
        case .habits: "circle.dashed"
        case .tasks: "checklist"
        case .boards: "rectangle.split.3x1"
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
    /// What is open over the lists.
    var sheet: DeskSheet?
    /// The project that is open in the third tab.
    var projectPath: [UUID] = []
    /// Set by a tap on the tab that is already open.
    private(set) var scrollToTop: ScrollRequest?
    var showCapture = false
    /// "light", "dark", or nil for the phone's own setting.
    var appearance: String? { didSet { prefs.appearance = appearance } }
    /// A partner who was added to someone's workspace: only the shared work, no Today, habits or journal.
    /// nil while it isn't known yet for this account.
    private(set) var sharedOnly: Bool?
    /// The board on screen, so a new item goes there.
    var currentBoard: UUID?
    /// Bumped after a write that other screens show (task completed from Today, capture).
    private(set) var dataVersion = 0

    let store: CredentialStore
    let prefs = AppPreferences()
    let focus = FocusController()
    let answers = AnswerQueue()
    let desk = DeskModel()
    private let urlSession: URLSession

    init(store: CredentialStore = KeychainCredentialStore(), urlSession: URLSession = .shared) {
        self.store = store
        self.urlSession = urlSession
        appearance = prefs.appearance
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
            // Also removes reminders left by a look around with sample data.
            RitualNotifications.cancelAll()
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

    /// Sample data instead of an account. Nothing is stored: the next launch is the sign-in screen again.
    func lookAround() {
        guard apply(.submit) else { return }
        signInError = nil
        adopt(Demo.credentials, session: Demo.session)
        apply(.loginSucceeded)
    }

    func signOut() async {
        guard apply(.signOutRequested) else { return }
        // Best effort: the local session ends whatever the server answers.
        if let client {
            _ = try? await client.send(API.deviceLogout())
        }
        clearLocal(forget: true)
        apply(.signOutFinished)
    }

    /// Any 401 from any screen ends the session.
    func handleUnauthorized() {
        guard session == .signedIn || session == .signingOut else { return }
        clearLocal()
        signInError = .unauthorized
        apply(.unauthorized)
    }

    private func adopt(_ creds: Credentials, session: URLSession? = nil) {
        credentials = creds
        let store = self.store
        // The Keychain is the source of truth, but if saving failed (e.g. a missing
        // access-group entitlement) this sign-in's token still works for this launch
        // instead of bouncing straight back to the sign-in screen.
        let signedInToken = creds.token
        client = APIClient(
            baseURL: creds.serverURL,
            token: { store.load()?.token ?? signedInToken },
            session: session ?? urlSession,
            onUnauthorized: { [weak self] in await self?.handleUnauthorized() }
        )
        focus.attach(self)
        answers.attach(self)
        desk.attach(self, demo: creds.serverURL == Demo.server)
        // Sample data shows the whole app; only a UI test asks for the partner's view.
        sharedOnly = creds.serverURL == Demo.server ? nil : prefs.sharedOnly(user: creds.user.id)
    }

    /// Asks the server once per account; after that the stored answer (or the choice in Settings) stands.
    func resolveAudience() async {
        guard sharedOnly == nil, let client, let user else { return }
        guard let spaces = try? await client.send(API.workspaces()) else {
            // Offline or an older server: the full app for now, asked again on the next launch.
            if self.user?.id == user.id, sharedOnly == nil { sharedOnly = false }
            return
        }
        guard self.user?.id == user.id else { return }
        setSharedOnly(WorkAudience.isSharedOnly(spaces))
    }

    func setSharedOnly(_ value: Bool) {
        guard let user else { return }
        prefs.setSharedOnly(value, user: user.id)
        sharedOnly = value
        if value { RitualNotifications.cancelAll() }
    }

    /// `forget`: the person signed out, so changes that weren't sent go too. A session that ended by itself keeps them.
    private func clearLocal(forget: Bool = false) {
        store.clear()
        SnapshotCache.clear()
        RitualNotifications.cancelAll()
        focus.detach()
        answers.detach()
        desk.detach(forget: forget)
        credentials = nil
        client = nil
        sharedOnly = nil
        currentBoard = nil
        sheet = nil
        projectPath = []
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

    /// Reload what is on screen; nothing was written, so the widgets stay as they are.
    func refreshScreens() { dataVersion &+= 1 }

    func didChangeData() {
        dataVersion &+= 1
        WidgetCenter.shared.reloadAllTimelines()
    }

    // MARK: Navigation

    func open(_ route: Route) { sheet = .route(route) }

    /// A tap on the open tab goes back to its start, then to the top.
    func tapTab(_ tab: AppTab) {
        guard selectedTab == tab else {
            selectedTab = tab
            return
        }
        if tab == .projects, !projectPath.isEmpty { projectPath = [] } else { scrollToTop = ScrollRequest(tab: tab) }
    }

    /// A new task starts where I am: on someone's page it is theirs, in a project it belongs there.
    var capturePreset: CapturePreset {
        switch selectedTab {
        case .today: CapturePreset()
        case .person: CapturePreset(person: desk.partner?.id)
        case .projects: CapturePreset(project: projectPath.last)
        }
    }

    /// The reminders follow today's plan, and a focus session may have started elsewhere.
    func updateReminders() async {
        guard sharedOnly == false, let client else { return }
        let plan = try? await client.send(API.plan(today))
        await RitualNotifications.reschedule(
            timeZone: timeZone, morning: prefs.morning, evening: prefs.evening,
            todayPlanned: plan?.isPlanned ?? false, todayReviewed: plan?.isReviewed ?? false
        )
        await focus.refresh()
    }

    /// `momentum://morning`, `momentum://focus`, `momentum://capture`, …
    func handle(url: URL) {
        guard url.scheme == "momentum", let host = url.host() else { return }
        if host == "capture" {
            showCapture = true
        } else if host == "today" {
            selectedTab = .today
            sheet = nil
        } else if let route = Route(rawValue: host) {
            open(route)
        }
    }
}

struct ScrollRequest: Equatable {
    let tab: AppTab
    let id = UUID()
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
