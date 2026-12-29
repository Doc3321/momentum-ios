import ActivityKit
import AppIntents
import MomentumKit
import SwiftUI
import WidgetKit

@main
struct MomentumWidgetBundle: WidgetBundle {
    var body: some Widget {
        TodayWidget()
        FocusLiveActivity()
    }
}

// MARK: - Today widget

struct TodayEntry: TimelineEntry {
    enum Content {
        case signedOut
        case data(tasks: [TaskItem], habits: [Habit], stale: Bool)
    }

    let date: Date
    let content: Content
}

struct TodayProvider: TimelineProvider {
    func placeholder(in context: Context) -> TodayEntry {
        TodayEntry(date: Date(), content: .data(tasks: [], habits: [], stale: false))
    }

    func getSnapshot(in context: Context, completion: @escaping @Sendable (TodayEntry) -> Void) {
        Task { completion(await Self.entry()) }
    }

    func getTimeline(in context: Context, completion: @escaping @Sendable (Timeline<TodayEntry>) -> Void) {
        Task {
            let entry = await Self.entry()
            // Refresh every 30 minutes and right after local midnight (a new day).
            let next = min(Date().addingTimeInterval(30 * 60), Self.nextMidnight())
            completion(Timeline(entries: [entry], policy: .after(next)))
        }
    }

    static func nextMidnight() -> Date {
        let tz = KeychainCredentialStore().load()?.user.timeZone ?? .current
        return LocalDate.today(in: tz).adding(days: 1).start(in: tz).addingTimeInterval(60)
    }

    /// Network first; the app's snapshot when offline; "sign in" without a session.
    static func entry() async -> TodayEntry {
        guard let session = SharedSession.client() else { return TodayEntry(date: Date(), content: .signedOut) }
        let (client, creds) = session
        let today = LocalDate.today(in: creds.user.timeZone)
        async let tasks = client.result(API.tasks(.today, limit: 50))
        async let habits = client.result(API.habits())
        switch (await tasks, await habits) {
        case (.success(let t), .success(let h)):
            SnapshotCache.save(TodaySnapshot(date: today, tasks: t, habits: h, savedAt: Date()))
            return TodayEntry(date: Date(), content: .data(tasks: t, habits: h, stale: false))
        default:
            let snapshot = SnapshotCache.load(today: today)
            return TodayEntry(date: Date(), content: .data(tasks: snapshot?.tasks ?? [], habits: snapshot?.habits ?? [], stale: true))
        }
    }
}

struct TodayWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "today", provider: TodayProvider()) { entry in
            TodayWidgetView(entry: entry)
                .containerBackground(Tokens.background, for: .widget)
        }
        .configurationDisplayName("Today")
        .description("Your next tasks and today's habits.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct TodayWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: TodayEntry

    var body: some View {
        switch entry.content {
        case .signedOut:
            VStack(alignment: .leading, spacing: 6) {
                Text("Momentum").font(.headline)
                Text("Open the app to sign in.").font(.caption).foregroundStyle(Tokens.muted)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        case .data(let tasks, let habits, let stale):
            let open = tasks.filter { $0.status == .open && $0.parentId == nil }
            let progress = HabitSummary.progress(habits)
            if family == .systemMedium {
                HStack(alignment: .top, spacing: 12) {
                    taskList(open, progress: progress, stale: stale)
                    habitButtons(habits)
                }
            } else {
                taskList(open, progress: progress, stale: stale)
            }
        }
    }

    private func taskList(_ open: [TaskItem], progress: (done: Int, due: Int), stale: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Today").font(.caption.weight(.semibold)).foregroundStyle(Tokens.signal)
                Spacer()
                if progress.due > 0 {
                    Text("\(progress.done)/\(progress.due)").font(.caption2).monospacedDigit().foregroundStyle(Tokens.muted)
                        .accessibilityLabel("\(progress.done) of \(progress.due) habits done")
                }
            }
            if open.isEmpty {
                Text("Nothing left today.").font(.caption).foregroundStyle(Tokens.muted)
            }
            ForEach(open.prefix(3)) { task in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Circle().strokeBorder(Tokens.borderStrong, lineWidth: 1.2).frame(width: 10, height: 10)
                    Text(task.title).font(.caption).lineLimit(2).foregroundStyle(Tokens.foreground)
                }
            }
            if open.count > 3 {
                Text("+\(open.count - 3) more").font(.caption2).monospacedDigit().foregroundStyle(Tokens.faint)
            }
            Spacer(minLength: 0)
            if stale { Text("Offline").font(.caption2).foregroundStyle(Tokens.faint) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .widgetURL(URL(string: "momentum://today"))
    }

    /// Interactive: one tap logs the habit (absolute count) without opening the app.
    private func habitButtons(_ habits: [Habit]) -> some View {
        let due = habits.filter { $0.kind == .build && $0.today.scheduled && $0.archivedAt == nil }.prefix(3)
        return VStack(alignment: .leading, spacing: 6) {
            Text("Habits").font(.caption.weight(.semibold)).foregroundStyle(Tokens.muted)
            ForEach(Array(due)) { habit in
                Button(intent: LogHabitIntent(habitId: habit.id, count: habit.countAfterTap)) {
                    HStack(spacing: 6) {
                        Image(systemName: habit.isDoneToday ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(habit.isDoneToday ? Tokens.signal : Tokens.faint)
                        Text(habit.name).font(.caption).lineLimit(1).foregroundStyle(Tokens.foreground)
                    }
                }
                .buttonStyle(.plain)
                .disabled(habit.isDoneToday)
                .accessibilityLabel(habit.isDoneToday ? "\(habit.name), done" : "Log \(habit.name)")
            }
            if due.isEmpty { Text("None due.").font(.caption).foregroundStyle(Tokens.faint) }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

// MARK: - Focus Live Activity

struct FocusLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: FocusActivityAttributes.self) { context in
            FocusLockScreenView(context: context)
                .activityBackgroundTint(Tokens.background)
                .activitySystemActionForegroundColor(Tokens.signal)
                .widgetURL(URL(string: "momentum://focus"))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label(context.attributes.title, systemImage: "timer")
                        .font(.caption).lineLimit(1)
                        .foregroundStyle(Tokens.signal)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    CountdownText(state: context.state).font(.title3.weight(.medium)).monospacedDigit()
                }
                DynamicIslandExpandedRegion(.bottom) {
                    Text(context.state.phase == .paused ? "Paused" : "\(context.state.plannedMinutes) min session")
                        .font(.caption).foregroundStyle(.secondary)
                }
            } compactLeading: {
                Image(systemName: context.state.phase == .paused ? "pause.fill" : "timer").foregroundStyle(Tokens.signal)
            } compactTrailing: {
                CountdownText(state: context.state).monospacedDigit().frame(maxWidth: 52)
            } minimal: {
                Image(systemName: "timer").foregroundStyle(Tokens.signal)
            }
            .widgetURL(URL(string: "momentum://focus"))
        }
    }
}

struct CountdownText: View {
    let state: FocusActivityAttributes.ContentState

    var body: some View {
        if state.phase == .running, let end = state.endsAt, end > Date() {
            Text(timerInterval: Date()...end, countsDown: true)
        } else {
            Text(FocusClock.format(state.remainingSeconds))
        }
    }
}

struct FocusLockScreenView: View {
    let context: ActivityViewContext<FocusActivityAttributes>

    var body: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Focus").font(.caption.weight(.semibold)).foregroundStyle(Tokens.signal)
                Text(context.attributes.title).font(.headline).lineLimit(1).foregroundStyle(Tokens.foreground)
                Text(context.state.phase == .paused ? "Paused" : "\(context.state.plannedMinutes) min")
                    .font(.caption).foregroundStyle(Tokens.muted)
            }
            Spacer()
            CountdownText(state: context.state)
                .font(.system(.largeTitle, design: .monospaced).weight(.medium))
                .monospacedDigit()
                .foregroundStyle(Tokens.foreground)
                .multilineTextAlignment(.trailing)
        }
        .padding(16)
    }
}
