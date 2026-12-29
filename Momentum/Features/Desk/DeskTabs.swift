import MomentumKit
import SwiftUI
import UIKit

/// What can open over the lists.
enum DeskSheet: Hashable, Identifiable {
    case job(UUID)
    case capture(CapturePreset)
    case triage
    case give
    case search
    case route(Route)

    var id: Self { self }
}

/// The app: Today, the person I work with, Projects, and one button that adds from anywhere.
struct DeskTabs: View {
    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        @Bindable var app = app
        ZStack {
            // All three stay alive, so each keeps its place.
            page(.today) { TodayScreen() }
            page(.person) { PersonScreen() }
            page(.projects) { ProjectsScreen() }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: Tokens.s2) {
                ToastBar()
                DeskBar()
            }
            .padding(.top, Tokens.s3)
            .background { LinearGradient(colors: [Tokens.background.opacity(0), Tokens.background], startPoint: .top, endPoint: .center).ignoresSafeArea() }
        }
        .ignoresSafeArea(.keyboard)
        .background(Tokens.background.ignoresSafeArea())
        .sheet(item: $app.sheet) { sheet in
            switch sheet {
            case .job(let id): JobSheet(id: id)
            case .capture(let preset): CaptureSheet(preset: preset)
            case .triage: TriageSheet()
            case .give: GiveSheet()
            case .search: SearchSheet()
            case .route(let route): RouteSheet(route: route)
            }
        }
        .onChange(of: app.showCapture) { _, show in
            // Asked for by a link, a shortcut or another screen.
            if show {
                app.showCapture = false
                app.sheet = .capture(app.capturePreset)
            }
        }
        .task(id: scenePhase) {
            // On screen: read now, then once a minute, so the other side's changes arrive by themselves.
            guard scenePhase == .active else { return }
            await app.desk.refresh()
            await app.updateReminders()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                if !Task.isCancelled { await app.desk.refresh() }
            }
        }
        .onChange(of: app.dataVersion) { _, _ in
            Task {
                await app.desk.refresh()
                await app.updateReminders()
            }
        }
        .onChange(of: app.desk.partner == nil) { _, alone in
            if alone, app.selectedTab == .person { app.selectedTab = .today }
        }
    }

    private func page(_ tab: AppTab, @ViewBuilder _ content: () -> some View) -> some View {
        let on = app.selectedTab == tab
        return content()
            .macColumn()
            .opacity(on ? 1 : 0)
            .allowsHitTesting(on)
            .accessibilityHidden(!on)
            .animation(Tokens.quick, value: on)
    }
}

private struct AddButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.93 : 1)
            .animation(Tokens.quick, value: configuration.isPressed)
    }
}

private struct DeskBar: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 0) {
                tab(.today, "Today") { Image(systemName: "sun.max").font(.system(size: 18, weight: .medium)) }
                if let person = app.desk.partner {
                    tab(.person, person.short) {
                        Text(person.initial).font(.system(size: 11, weight: .semibold)).frame(width: 22, height: 22)
                            .overlay { Circle().strokeBorder(lineWidth: 1.6) }
                    }
                }
                tab(.projects, "Projects") { Image(systemName: "square.stack").font(.system(size: 18, weight: .medium)) }
            }
            .padding(4)
            .frame(height: 60)
            .background(Tokens.elevated, in: Capsule())
            .overlay { Capsule().strokeBorder(Tokens.border) }
            add
        }
        .padding(.horizontal, Tokens.gutter)
        .padding(.bottom, 2)
        .frame(maxWidth: 560)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    private func tab(_ tab: AppTab, _ title: String, @ViewBuilder icon: () -> some View) -> some View {
        let on = app.selectedTab == tab
        return Button { app.tapTab(tab) } label: {
            VStack(spacing: 2) {
                icon().frame(height: 24)
                Text(title).font(.caption.weight(.semibold)).lineLimit(1)
            }
            .foregroundStyle(on ? Tokens.signal : Tokens.faint)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(on ? Tokens.signalSoft : .clear, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("tab.\(tab)")
    }

    /// Tap to type, hold to speak. A real button, so a quick tap always counts.
    private var add: some View {
        Button { open(speak: false) } label: {
            Image(systemName: "plus").font(.system(size: 24, weight: .medium)).foregroundStyle(Tokens.onSignal)
                .frame(width: 60, height: 60)
                .background(Tokens.signal, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(AddButtonStyle())
        .simultaneousGesture(LongPressGesture(minimumDuration: 0.38).onEnded { _ in
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            open(speak: true)
        })
        .accessibilityLabel("New task")
        .accessibilityHint("Hold to speak")
        .accessibilityIdentifier("add")
        .accessibilityAction(named: "Speak") { open(speak: true) }
    }

    private func open(speak: Bool) {
        // Letting go after a hold also counts as a tap: the sheet is already there.
        guard app.sheet == nil else { return }
        var preset = app.capturePreset
        preset.speak = speak
        app.sheet = .capture(preset)
    }
}

/// A screen that isn't part of every day, over the lists.
struct RouteSheet: View {
    @Environment(\.dismiss) private var dismiss
    let route: Route

    var body: some View {
        Group {
            // Habits brings its own navigation bar.
            if route == .habits {
                HabitsView()
            } else {
                NavigationStack {
                    RouteView(route: route)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                        }
                }
            }
        }
        .presentationDetents([.large])
        .deskSheet()
    }
}

/// Destination for every Route.
struct RouteView: View {
    let route: Route

    var body: some View {
        switch route {
        case .habits: HabitsView()
        case .morning: MorningView()
        case .evening: EveningView()
        case .focus: FocusView()
        case .journal: JournalView()
        case .concerns: ConcernsView()
        case .decisions: DecisionsView()
        case .ventures: VenturesView()
        case .tasks: TasksView()
        case .boards: BoardsView()
        case .settings: SettingsView()
        }
    }
}

/// The shared spaces as boards: every status, meeting notes and the decisions log.
struct BoardsView: View {
    @Environment(AppModel.self) private var app
    @State private var loader: Loader<[WorkspaceSummary]>?

    var body: some View {
        List {
            if let loader {
                LoadView(state: loader.state, emptyMessage: "No shared spaces yet.", retry: { Task { await loader.load() } }) { spaces in
                    ForEach(spaces) { space in
                        NavigationLink(value: WorkRoute.workspace(space)) { Text(space.name).font(.mBody).frame(minHeight: 52) }
                    }
                }
                .canvasRow()
            }
        }
        .listStyle(.plain)
        .canvas()
        .navigationTitle("Boards")
        .navigationDestination(for: WorkRoute.self) { $0.view }
        .task {
            if loader == nil { loader = app.loader { API.workspaces() } }
            await loader?.load()
        }
    }
}

struct FocusBanner: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        Button { app.open(.focus) } label: {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                HStack {
                    Image(systemName: "timer").foregroundStyle(Tokens.signal)
                    Text(app.focus.session?.title ?? "Focus").font(.mBody).foregroundStyle(Tokens.foreground).lineLimit(1)
                    Spacer()
                    Text(app.focus.phase == .running ? FocusClock.format(app.focus.remaining(at: context.date)) : "Paused")
                        .font(.mBody).monospacedDigit().foregroundStyle(Tokens.muted)
                }
                .padding(.horizontal, Tokens.s4)
                .frame(minHeight: 48)
                .background(Tokens.raised, in: Capsule())
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Focus session in progress. Open focus.")
    }
}
