import MomentumKit
import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        Group {
            switch app.session {
            case .launching:
                Tokens.background.ignoresSafeArea()
            case .signedOut, .signingIn:
                SignInView()
            case .signedIn, .signingOut:
                MainTabs()
            }
        }
        .animation(Tokens.sheet, value: app.session)
    }
}

/// System TabView (Liquid Glass on iOS 26): Today, Tasks, Habits, Work, and a
/// separate capture button (the trailing search-role slot) that opens quick add.
struct MainTabs: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var app = app
        TabView(selection: $app.selectedTab) {
            Tab("Today", systemImage: "sun.max", value: AppTab.today) {
                TodayView()
            }
            Tab("Tasks", systemImage: "checklist", value: AppTab.tasks) {
                TasksView()
            }
            Tab("Habits", systemImage: "circle.dashed", value: AppTab.habits) {
                HabitsView()
            }
            Tab("Work", systemImage: "person.2", value: AppTab.work) {
                WorkView()
            }
            Tab("Capture", systemImage: "plus", value: AppTab.capture, role: .search) {
                Color.clear
            }
        }
        .tabBarMinimizeBehavior(.onScrollDown)
        .onChange(of: app.selectedTab) { old, new in
            // "Capture" opens the sheet and keeps the current tab.
            if new == .capture {
                app.selectedTab = old == .capture ? .today : old
                app.showCapture = true
            }
        }
        .sheet(isPresented: $app.showCapture) {
            QuickAddSheet()
                .presentationDetents([.medium, .large])
        }
    }

}
