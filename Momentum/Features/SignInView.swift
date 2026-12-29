import MomentumKit
import SwiftUI

/// The public source has no server address in it; a release build may fill one in (`MOMENTUM_HOST`).
enum BuiltInServer {
    static var host: String? { trimmedOrNil(Bundle.main.object(forInfoDictionaryKey: "MomentumServer") as? String) }
}

/// Sign in with a device session. The server is typed by the person only when the build has none.
struct SignInView: View {
    @Environment(AppModel.self) private var app
    @State private var server = ""
    @State private var editServer = false
    @State private var email = ""
    @State private var password = ""
    @FocusState private var field: Field?

    enum Field { case server, email, password }

    private var canSubmit: Bool {
        ServerAddress.normalize(server) != nil && email.contains("@") && !password.isEmpty && app.session != .signingIn
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Tokens.s6) {
                VStack(alignment: .leading, spacing: Tokens.s2) {
                    Text("Momentum")
                        .font(.mDisplay)
                        .foregroundStyle(Tokens.foreground)
                    Text("Sign in to your server.")
                        .font(.mBody)
                        .foregroundStyle(Tokens.muted)
                }
                .padding(.top, Tokens.s8 * 2)

                VStack(spacing: Tokens.s3) {
                    if editServer || BuiltInServer.host == nil {
                        InputField(title: "Server", text: $server, prompt: "https://momentum.example.com")
                            .textContentType(.URL)
                            .keyboardType(.URL)
                            .focused($field, equals: .server)
                            .submitLabel(.next)
                            .onSubmit { field = .email }
                    }
                    InputField(title: "Email", text: $email, prompt: "you@example.com")
                        .textContentType(.username)
                        .keyboardType(.emailAddress)
                        .focused($field, equals: .email)
                        .submitLabel(.next)
                        .onSubmit { field = .password }
                    InputField(title: "Password", text: $password, secure: true)
                        .textContentType(.password)
                        .focused($field, equals: .password)
                        .submitLabel(.go)
                        .onSubmit(submit)
                }

                if let error = app.signInError {
                    Text(error.userMessage)
                        .font(.mMeta)
                        .foregroundStyle(error == .unauthorized ? Tokens.muted : Tokens.destructive)
                        .accessibilityLabel("Error: \(error.userMessage)")
                }

                Button(action: submit) {
                    HStack {
                        if app.session == .signingIn { ProgressView().tint(Tokens.onSignal) }
                        Text(app.session == .signingIn ? "Signing in" : "Sign in")
                            .font(.mBody.weight(.semibold))
                    }
                    .frame(maxWidth: .infinity, minHeight: Tokens.target)
                }
                .buttonStyle(.pillProminent)
                .disabled(!canSubmit)

                Button("Look around with sample data") { app.lookAround() }
                    .font(.mBody).foregroundStyle(Tokens.signal).buttonStyle(.plain).frame(minHeight: Tokens.target)
                    .disabled(app.session == .signingIn)
                    .accessibilityIdentifier("signin.sample")

                if BuiltInServer.host != nil, !editServer {
                    Button("Use another server") { editServer = true }
                        .font(.mMeta).foregroundStyle(Tokens.muted).buttonStyle(.plain).frame(minHeight: Tokens.target)
                }
            }
            .padding(.horizontal, Tokens.gutter)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Tokens.background.ignoresSafeArea())
        .onAppear {
            if server.isEmpty { server = app.prefs.lastServer ?? BuiltInServer.host ?? "" }
            if let email = app.user?.email, self.email.isEmpty { self.email = email }
        }
    }

    private func submit() {
        guard canSubmit else { return }
        let (s, e, p) = (server, email, password)
        Task {
            await app.signIn(server: s, email: e, password: p)
            if app.session == .signedIn { password = "" }
        }
    }
}

struct InputField: View {
    let title: String
    @Binding var text: String
    var prompt: String = ""
    var secure = false

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.s1) {
            Text(title).font(.mSection).foregroundStyle(Tokens.faint)
            Group {
                if secure {
                    SecureField(title, text: $text, prompt: Text(prompt))
                } else {
                    TextField(title, text: $text, prompt: Text(prompt).foregroundStyle(Tokens.faint))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
            }
            .font(.mBody)
            .padding(.horizontal, Tokens.s3)
            .frame(minHeight: Tokens.target + 4)
            .background(Tokens.sunken, in: RoundedRectangle(cornerRadius: Tokens.radiusControl))
            .overlay(RoundedRectangle(cornerRadius: Tokens.radiusControl).strokeBorder(Tokens.borderStrong))
        }
    }
}
