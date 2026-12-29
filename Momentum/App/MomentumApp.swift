import MomentumKit
import SwiftUI
import UIKit
import UserNotifications

@main
struct MomentumApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var app = MomentumApp.makeModel()

    private static func makeModel() -> AppModel {
        #if DEBUG
        if Demo.isOn {
            let model = AppModel(store: Demo.store, urlSession: Demo.session)
            switch ProcessInfo.processInfo.environment["MOMENTUM_TAB"] {
            case "person": model.selectedTab = .person
            case "projects": model.selectedTab = .projects
            default: break
            }
            model.appearance = ProcessInfo.processInfo.environment["MOMENTUM_LOOK"]
            return model
        }
        #endif
        return AppModel()
    }

    @Environment(\.scenePhase) private var scenePhase

    /// The phone's own setting unless Settings says otherwise. The shared-work view stays dark by default.
    private var look: ColorScheme? {
        switch app.appearance {
        case "light": .light
        case "dark": .dark
        default: app.sharedOnly == true ? .dark : nil
        }
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(app)
                .tint(Tokens.signal)
                .preferredColorScheme(look)
                .onAppear {
                    delegate.app = app
                    app.launch()
                    #if targetEnvironment(macCatalyst)
                    MacWindow.setUp()
                    #endif
                }
                .onOpenURL { app.handle(url: $0) }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active, app.session == .signedIn {
                        Task { await app.focus.refresh() }
                    }
                    // An answer still inside its undo window is sent before the app is suspended.
                    if phase == .background {
                        Task { await app.answers.flush() }
                        Task { await app.desk.flush() }
                    }
                }
        }
        #if targetEnvironment(macCatalyst)
        .defaultSize(width: 1100, height: 760)
        .commands { MacCommands(app: app) }
        #endif
    }
}

/// Routes notification taps ("Open review") to the right screen.
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    @MainActor weak var app: AppModel?

    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        RitualNotifications.registerCategory()
        return true
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let route = response.notification.request.content.userInfo["route"] as? String
        await MainActor.run {
            if let route, let target = Route(rawValue: route) { app?.open(target) }
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
}
