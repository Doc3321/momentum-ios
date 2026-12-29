/// The sign-in flow.
///
/// ```
/// launching --restoreFound--> signedIn        launching --restoreMissing--> signedOut
/// signedOut --submit--> signingIn --loginSucceeded--> signedIn
///                       signingIn --loginFailed--> signedOut
/// signedIn --signOutRequested--> signingOut --signOutFinished--> signedOut
/// signedIn | signingIn | signingOut --unauthorized--> signedOut
/// ```
public enum SessionState: String, Equatable, Sendable, CaseIterable {
    case launching, signedOut, signingIn, signedIn, signingOut
}

public enum SessionEvent: String, Equatable, Sendable, CaseIterable {
    case restoreFound, restoreMissing, submit, loginSucceeded, loginFailed, unauthorized, signOutRequested, signOutFinished
}

public enum SessionMachine {
    public static func transition(_ from: SessionState, _ event: SessionEvent) -> Step<SessionState> {
        switch (from, event) {
        // Launch: the Keychain decides.
        case (.launching, .restoreFound): return .move(.signedIn)
        case (.launching, .restoreMissing): return .move(.signedOut)
        case (.launching, .submit), (.launching, .loginSucceeded), (.launching, .loginFailed),
             (.launching, .unauthorized), (.launching, .signOutRequested), (.launching, .signOutFinished):
            return .refuse

        // Signed out: only a submit moves; stray sign-out signals are harmless replays.
        case (.signedOut, .submit): return .move(.signingIn)
        case (.signedOut, .unauthorized), (.signedOut, .signOutRequested), (.signedOut, .signOutFinished): return .stay
        case (.signedOut, .restoreFound), (.signedOut, .restoreMissing), (.signedOut, .loginSucceeded), (.signedOut, .loginFailed):
            return .refuse

        // Signing in: a second tap on "Sign in" is a no-op.
        case (.signingIn, .submit): return .stay
        case (.signingIn, .loginSucceeded): return .move(.signedIn)
        case (.signingIn, .loginFailed), (.signingIn, .unauthorized): return .move(.signedOut)
        case (.signingIn, .restoreFound), (.signingIn, .restoreMissing), (.signingIn, .signOutRequested), (.signingIn, .signOutFinished):
            return .refuse

        // Signed in: any 401 ends the session.
        case (.signedIn, .unauthorized): return .move(.signedOut)
        case (.signedIn, .signOutRequested): return .move(.signingOut)
        case (.signedIn, .loginSucceeded), (.signedIn, .restoreFound): return .stay
        case (.signedIn, .submit), (.signedIn, .loginFailed), (.signedIn, .restoreMissing), (.signedIn, .signOutFinished):
            return .refuse

        // Signing out: the local session is cleared whatever the server says.
        case (.signingOut, .signOutRequested): return .stay
        case (.signingOut, .signOutFinished), (.signingOut, .unauthorized): return .move(.signedOut)
        case (.signingOut, .restoreFound), (.signingOut, .restoreMissing), (.signingOut, .submit),
             (.signingOut, .loginSucceeded), (.signingOut, .loginFailed):
            return .refuse
        }
    }
}
