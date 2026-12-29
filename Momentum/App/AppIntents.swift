import AppIntents
import Foundation
import MomentumKit
import WidgetKit

/// "Add task" for Shortcuts and Siri. The id is generated once per run, so a
/// retry inside the client cannot create two tasks.
struct AddTaskIntent: AppIntent {
    static var title: LocalizedStringResource { "Add task" }
    static var description: IntentDescription { IntentDescription("Adds a task to Momentum.") }

    @Parameter(title: "Title") var taskTitle: String
    @Parameter(title: "Due today", default: false) var dueToday: Bool

    static var parameterSummary: some ParameterSummary {
        Summary("Add \(\.$taskTitle) to Momentum") { \.$dueToday }
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let session = SharedSession.client() else { throw IntentFailure.signedOut }
        let (client, creds) = session
        guard let title = trimmedOrNil(taskTitle) else { throw IntentFailure.failed("The task needs a title.") }
        let due = dueToday ? LocalDate.today(in: creds.user.timeZone) : nil
        do {
            _ = try await client.send(API.createTask(id: UUID(), title: String(title.prefix(500)), dueDate: due))
        } catch {
            throw IntentFailure.failed(error.userMessage)
        }
        WidgetCenter.shared.reloadAllTimelines()
        return .result(dialog: "Added \(title).")
    }
}

/// "Start focus" for Shortcuts and Siri; the Live Activity starts with it.
struct StartFocusIntent: AppIntent {
    static var title: LocalizedStringResource { "Start focus" }
    static var description: IntentDescription { IntentDescription("Starts a timed focus session in Momentum.") }

    @Parameter(title: "Minutes", default: 25, inclusiveRange: (1, 480)) var minutes: Int
    @Parameter(title: "Working on") var intention: String?

    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let session = SharedSession.client() else { throw IntentFailure.signedOut }
        let (client, _) = session
        let started: FocusSession
        do {
            started = try await client.send(API.startFocus(id: UUID(), kind: minutes >= 50 ? .deepWork : .pomodoro,
                                                          minutes: minutes, taskId: nil, intention: intention))
        } catch {
            if case .conflict = error { throw IntentFailure.failed("A focus session is already running.") }
            throw IntentFailure.failed(error.userMessage)
        }
        let skew = FocusClock.skew(serverNow: started.serverNow, deviceNow: Date())
        await FocusActivity.sync(session: started, skew: skew)
        return .result(dialog: "Focus started for \(minutes) minutes.")
    }
}

struct MomentumShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: AddTaskIntent(),
            phrases: ["Add a task in \(.applicationName)", "Capture in \(.applicationName)"],
            shortTitle: "Add task",
            systemImageName: "plus.circle"
        )
        AppShortcut(
            intent: StartFocusIntent(),
            phrases: ["Start focus in \(.applicationName)", "Focus with \(.applicationName)"],
            shortTitle: "Start focus",
            systemImageName: "timer"
        )
    }
}
