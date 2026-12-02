import MomentumKit
import SwiftUI

/// Sign in with a device session. The server address is typed by the user;
/// no host is ever built into the app.
struct SignInView: View {
    @Environment(AppModel.self) private var app
    @State private var server = ""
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
                    InputField(title: "Server", text: $server, prompt: "https://momentum.example.com")
                        .textContentType(.URL)
                        .keyboardType(.URL)
                        .focused($field, equals: .server)
                        .submitLabel(.next)
                        .onSubmit { field = .email }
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
                        if app.session == .signingIn { ProgressView().tint(.white) }
                        Text(app.session == .signingIn ? "Signing in" : "Sign in")
                            .font(.mBody.weight(.semibold))
                    }
                    .frame(maxWidth: .infinity, minHeight: Tokens.target)
                }
                .buttonStyle(.glassProminent)
                .tint(Tokens.signal)
                .disabled(!canSubmit)
            }
            .padding(.horizontal, Tokens.gutter)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Tokens.background.ignoresSafeArea())
        .onAppear {
            if server.isEmpty { server = app.prefs.lastServer ?? "" }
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
