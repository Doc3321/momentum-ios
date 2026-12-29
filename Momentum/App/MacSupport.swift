import SwiftUI
import UIKit

extension View {
    /// On the Mac a list as wide as the window is hard to read: keep it a comfortable column in the middle.
    @ViewBuilder
    func macColumn() -> some View {
        #if targetEnvironment(macCatalyst)
        self.frame(maxWidth: 760)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Tokens.background.ignoresSafeArea())
        #else
        self
        #endif
    }
}

#if targetEnvironment(macCatalyst)
/// Menu bar: go to a screen, and capture from anywhere.
struct MacCommands: Commands {
    let app: AppModel

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button(app.sharedOnly == true ? "New item" : "Capture") { app.showCapture = true }
                .keyboardShortcut("n")
                .disabled(app.session != .signedIn)
        }
        CommandMenu("Go") {
            Group {
                Button("Today") { app.selectedTab = .today }.keyboardShortcut("1")
                Button(app.desk.partner?.short ?? "Partner") { app.selectedTab = .person }.keyboardShortcut("2")
                    .disabled(app.desk.partner == nil)
                Button("Projects") { app.selectedTab = .projects }.keyboardShortcut("3")
                Button("Search") { app.sheet = .search }.keyboardShortcut("f")
                Button("Settings") { app.sheet = .route(.settings) }.keyboardShortcut(",")
            }
            .disabled(app.sharedOnly != false)
            Button("Refresh") { app.refreshScreens() }.keyboardShortcut("r")
        }
    }
}

enum MacWindow {
    @MainActor
    static func setUp() {
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            scene.sizeRestrictions?.minimumSize = CGSize(width: 760, height: 560)
            scene.titlebar?.titleVisibility = .hidden
        }
    }
}
#endif
