import AppIntents
import Foundation
import MomentumKit
import WidgetKit

/// The API client for widgets and App Intents, built from the shared Keychain item.
enum SharedSession {
    static func client() -> (APIClient, Credentials)? {
        let store = KeychainCredentialStore()
        guard let creds = store.load() else { return nil }
        let client = APIClient(baseURL: creds.serverURL, token: { creds.token }, retry: RetryPolicy(maxAttempts: 2))
        return (client, creds)
    }
}

enum IntentFailure: Error, CustomLocalizedStringResourceConvertible {
    case signedOut
    case failed(String)

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .signedOut: "Open Momentum and sign in first."
        case .failed(let message): "\(message)"
        }
    }
}

/// One-tap habit log from the widget: sets today's absolute count, so a repeat tap is harmless.
struct LogHabitIntent: AppIntent {
    static var title: LocalizedStringResource { "Log habit" }
    static var description: IntentDescription { IntentDescription("Records today's habit check-in.") }
    static var isDiscoverable: Bool { false }

    @Parameter(title: "Habit id") var habitId: String
    @Parameter(title: "Count") var count: Int

    init() {}

    init(habitId: UUID, count: Int) {
        self.habitId = habitId.uuidString
        self.count = count
    }

    func perform() async throws -> some IntentResult {
        guard let session = SharedSession.client() else { throw IntentFailure.signedOut }
        let (client, creds) = session
        guard let id = UUID(uuidString: habitId) else { throw IntentFailure.failed("Unknown habit.") }
        let today = LocalDate.today(in: creds.user.timeZone)
        do {
            _ = try await client.send(API.logHabit(id, date: today, count: count))
        } catch {
            throw IntentFailure.failed(error.userMessage)
        }
        WidgetCenter.shared.reloadAllTimelines()
        return .result()
    }
}
