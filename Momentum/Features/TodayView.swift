import MomentumKit
import SwiftUI
import WidgetKit

struct TodayData: LoadableContent {
    var tasks: [TaskItem]
    var habits: [Habit]
    var summary: TodaySummary?
    var plan: Plan?
    /// Today is never "empty": its sections say so themselves.
    var isEmptyContent: Bool { false }
}

/// Today: one job — do the next thing.
struct TodayView: View {
    @Environment(AppModel.self) private var app
    @State private var loader: Loader<TodayData>?
    @State private var writeError: APIError?

    var body: some View {
        @Bindable var app = app
        NavigationStack(path: $app.todayPath) {
            Group {
                if let loader {
                    List {
                        LoadView(state: loader.state, emptyMessage: "", retry: reload) { data in
                            content(data)
                        }
                        .canvasRow()
                    }
                    .listStyle(.plain)
                    .refreshable { await loader.load() }
                } else {
                    ProgressView()
                }
            }
            .canvas()
            .navigationTitle("Today")
            .toolbar { menu }
            .navigationDestination(for: Route.self) { RouteView(route: $0) }
        }
        .task(id: app.dataVersion) {
            if loader == nil { loader = makeLoader() }
            await loader?.load()
            afterLoad()
        }
    }

    // MARK: Content

    @ViewBuilder
    private func content(_ data: TodayData) -> some View {
        let today = app.today
        let now = Date()
        VStack(alignment: .leading, spacing: Tokens.s5) {
            Text(now.formatted(.dateTime.weekday(.wide).month(.wide).day()))
                .font(.mMeta)
                .foregroundStyle(Tokens.muted)

            if let writeError {
                ErrorLine(error: writeError) { self.writeError = nil }
            }

            if app.focus.phase.isLive {
                FocusBanner()
            }

            ritualCard(RitualCard.pick(hour: localHour(now, in: app.timeZone), plan: data.plan), plan: data.plan)

            if let event = data.summary?.nextEvent(now: now) {
                NextEventRow(event: event)
            }

            habitsRow(data.habits)

            tasksSection(data.tasks, today: today)
        }
        .padding(.vertical, Tokens.s3)
    }

    @ViewBuilder
    private func ritualCard(_ card: RitualCard, plan: Plan?) -> some View {
        switch card {
        case .morning:
            RitualCardView(
                context: "Before the day starts: an intention and what could get in the way.",
                action: "Plan the day"
            ) { app.open(.morning) }
        case .evening:
            RitualCardView(
                context: plan?.intention.map { "This morning: “\($0)”" } ?? "The day is done. Look back before you close it.",
                action: "Review the day"
            ) { app.open(.evening) }
        case .none:
            EmptyView()
        }
    }

    @ViewBuilder
    private func habitsRow(_ habits: [Habit]) -> some View {
        let active = habits.filter { $0.archivedAt == nil && ($0.today.scheduled || $0.kind == .reduce) }
        if !active.isEmpty {
            let progress = HabitSummary.progress(habits)
            VStack(alignment: .leading, spacing: Tokens.s2) {
                HStack {
                    SectionLabel(title: "Habits")
                    Spacer()
                    Text("\(progress.done) of \(progress.due) done")
                        .font(.mMeta).monospacedDigit().foregroundStyle(Tokens.muted)
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: Tokens.s4) {
                        ForEach(active) { habit in
                            Button { Task { await log(habit) } } label: {
                                VStack(spacing: Tokens.s1) {
                                    HabitRing(habit: habit)
                                    Text(habit.name)
                                        .font(.mCaption)
                                        .foregroundStyle(Tokens.muted)
                                        .lineLimit(2)
                                        .multilineTextAlignment(.center)
                                        .frame(width: 72)
                                }
                                .frame(minWidth: Tokens.target, minHeight: Tokens.target)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("\(habit.name), \(habit.isDoneToday ? "done" : "\(habit.today.count) of \(habit.targetCount)")")
                            .accessibilityHint("Logs one for today")
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func tasksSection(_ tasks: [TaskItem], today: LocalDate) -> some View {
        let open = tasks.filter { $0.status == .open && $0.parentId == nil }
        let done = tasks.filter { $0.status == .done && $0.parentId == nil }
        VStack(alignment: .leading, spacing: 0) {
            SectionLabel(title: "Next", count: open.count)
                .padding(.bottom, Tokens.s1)
            if open.isEmpty {
                EmptyState(message: done.isEmpty ? "Nothing due today. Capture what's next." : "Everything for today is done.",
                           actionTitle: "Capture") { app.showCapture = true }
            }
            ForEach(open) { task in
                TaskRow(task: task, today: today, showDue: task.dueDate != today) {
                    Task { await complete(task) }
                }
                .swipeActions(edge: .leading, allowsFullSwipe: true) {
                    Button { Task { await complete(task) } } label: { Label("Complete", systemImage: "checkmark") }
                        .tint(Tokens.success)
                }
                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                    Button { Task { await schedule(task, to: today.adding(days: 1)) } } label: { Label("Tomorrow", systemImage: "arrow.right") }
                        .tint(Tokens.signal)
                }
                .contextMenu {
                    Button("Focus on this", systemImage: "timer") {
                        Task {
                            await app.focus.start(minutes: 25, intention: task.title, taskId: task.id)
                            app.open(.focus)
                        }
                    }
                    Button("Move to inbox", systemImage: "tray") { Task { await schedule(task, to: nil) } }
                }
                Divider().overlay(Tokens.border)
            }
            if !done.isEmpty {
                Text("\(done.count) done today")
                    .font(.mMeta).monospacedDigit().foregroundStyle(Tokens.faint)
                    .padding(.top, Tokens.s3)
            }
        }
    }

    // MARK: Menu

    private var menu: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Section("Practice") {
                    ForEach([Route.morning, .evening, .concerns, .journal]) { route in
                        Button(route.title, systemImage: route.symbol) { app.open(route) }
                    }
                }
                Section {
                    ForEach([Route.focus, .decisions, .ventures]) { route in
                        Button(route.title, systemImage: route.symbol) { app.open(route) }
                    }
                }
                Button(Route.settings.title, systemImage: Route.settings.symbol) { app.open(.settings) }
            } label: {
                Image(systemName: "ellipsis")
                    .frame(width: Tokens.target, height: Tokens.target)
            }
            .accessibilityLabel("More")
        }
    }

    // MARK: Data

    private func makeLoader() -> Loader<TodayData> {
        let cached = SnapshotCache.load(today: app.today).map { TodayData(tasks: $0.tasks, habits: $0.habits) }
        return Loader(cached: cached) { [app] () async throws(APIError) -> TodayData in
            guard let client = app.client else { throw .unauthorized }
            let today = app.today
            async let tasks = client.result(API.tasks(.today))
            async let habits = client.result(API.habits())
            async let summary = client.result(API.today())
            async let plan = client.result(API.plan(today))
            let t = try await tasks.get()
            let h = try await habits.get()
            // Summary and plan are secondary: Today still works without them.
            let s = try? await summary.get()
            let p = try? await plan.get()
            return TodayData(tasks: t, habits: h, summary: s, plan: p)
        }
    }

    private func reload() { Task { await loader?.load() } }

    private func afterLoad() {
        guard let state = loader?.state, case .loaded(let data) = state else { return }
        SnapshotCache.save(TodaySnapshot(date: app.today, tasks: data.tasks, habits: data.habits, savedAt: Date()))
        WidgetCenter.shared.reloadAllTimelines()
        let plan = data.plan
        let prefs = app.prefs
        let tz = app.timeZone
        Task {
            await RitualNotifications.reschedule(
                timeZone: tz, morning: prefs.morning, evening: prefs.evening,
                todayPlanned: plan?.isPlanned ?? false, todayReviewed: plan?.isReviewed ?? false
            )
            await app.focus.refresh()
        }
    }

    private func complete(_ task: TaskItem) async {
        guard task.status == .open else { return }
        loader?.mutate { data in
            if let i = data.tasks.firstIndex(where: { $0.id == task.id }) { data.tasks[i].status = .done }
        }
        switch await app.send(API.completeTask(task.id)) {
        case .success(let updated):
            loader?.mutate { data in
                if let i = data.tasks.firstIndex(where: { $0.id == task.id }) { data.tasks[i] = updated }
            }
            writeError = nil
            WidgetCenter.shared.reloadAllTimelines()
        case .failure(let error):
            loader?.mutate { data in
                if let i = data.tasks.firstIndex(where: { $0.id == task.id }) { data.tasks[i].status = task.status }
            }
            handle(error)
        }
    }

    private func schedule(_ task: TaskItem, to date: LocalDate?) async {
        loader?.mutate { $0.tasks.removeAll { $0.id == task.id } }
        switch await app.send(API.scheduleTask(task.id, dueDate: date)) {
        case .success:
            writeError = nil
            WidgetCenter.shared.reloadAllTimelines()
        case .failure(let error):
            handle(error)
            await loader?.load()
        }
    }

    private func log(_ habit: Habit) async {
        let count = habit.countAfterTap
        guard count != habit.today.count else { return }
        loader?.mutate { data in
            if let i = data.habits.firstIndex(where: { $0.id == habit.id }) {
                data.habits[i].today.count = count
                if habit.kind == .build, count >= habit.targetCount { data.habits[i].today.outcome = .done }
            }
        }
        switch await app.send(API.logHabit(habit.id, date: app.today, count: count)) {
        case .success(let updated):
            loader?.mutate { data in
                if let i = data.habits.firstIndex(where: { $0.id == habit.id }) { data.habits[i] = updated }
            }
            writeError = nil
            WidgetCenter.shared.reloadAllTimelines()
        case .failure(let error):
            loader?.mutate { data in
                if let i = data.habits.firstIndex(where: { $0.id == habit.id }) { data.habits[i] = habit }
            }
            handle(error)
        }
    }

    private func handle(_ error: APIError) {
        if case .conflict = error {
            reload()
        } else if error != .unauthorized {
            writeError = error
        }
    }
}

/// The one contextual ritual card: a line of context and one button.
struct RitualCardView: View {
    let context: String
    let action: String
    let perform: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.s3) {
            Text(context)
                .font(.mBody)
                .foregroundStyle(Tokens.foreground)
            Button(action: perform) {
                Text(action).font(.mBodySmall.weight(.semibold)).frame(minHeight: Tokens.target - 8)
            }
            .buttonStyle(.glassProminent)
            .tint(Tokens.signal)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Tokens.s4)
        .background(Tokens.sunken, in: RoundedRectangle(cornerRadius: Tokens.radiusPanel))
        .overlay(RoundedRectangle(cornerRadius: Tokens.radiusPanel).strokeBorder(Tokens.border))
    }
}

struct NextEventRow: View {
    let event: EventInstance

    var body: some View {
        HStack(spacing: Tokens.s3) {
            RoundedRectangle(cornerRadius: 2).fill(Tokens.info).frame(width: 3, height: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(event.title).font(.mBody).foregroundStyle(Tokens.foreground).lineLimit(1)
                Text(event.allDay ? "All day" : "\(DateText.time(event.startsAt)) – \(DateText.time(event.endsAt))")
                    .font(.mMeta).monospacedDigit().foregroundStyle(Tokens.muted)
            }
            Spacer()
            if let location = event.location {
                Text(location).font(.mMeta).foregroundStyle(Tokens.faint).lineLimit(1)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Next event: \(event.title)")
    }
}

struct FocusBanner: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        Button { app.open(.focus) } label: {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                HStack {
                    Image(systemName: "timer").foregroundStyle(Tokens.signal)
                    Text(app.focus.session?.title ?? "Focus").font(.mBody).lineLimit(1)
                    Spacer()
                    Text(app.focus.phase == .running ? FocusClock.format(app.focus.remaining(at: context.date)) : "Paused")
                        .font(.mBody).monospacedDigit().foregroundStyle(Tokens.muted)
                }
                .padding(Tokens.s3)
                .frame(minHeight: Tokens.target)
                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Tokens.radiusPanel))
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Focus session in progress. Open focus.")
    }
}

/// Destination for every Route.
struct RouteView: View {
    let route: Route

    var body: some View {
        switch route {
        case .morning: MorningView()
        case .evening: EveningView()
        case .focus: FocusView()
        case .concerns: ConcernsView()
        case .decisions: DecisionsView()
        case .ventures: VenturesView()
        case .journal: JournalView()
        case .settings: SettingsView()
        }
    }
}
