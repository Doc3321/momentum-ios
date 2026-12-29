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
                SignInView().macColumn()
            case .signedIn, .signingOut:
                switch app.sharedOnly {
                case nil: Tokens.background.ignoresSafeArea().overlay { ProgressView() }.task { await app.resolveAudience() }
                case true?: SharedWorkView()
                case false?: DeskTabs()
                }
            }
        }
        .animation(Tokens.sheet, value: app.session)
        .animation(Tokens.sheet, value: app.sharedOnly)
    }
}
