import Foundation
import Testing
@testable import MomentumKit

// Every test here loops over every (state, event) pair. Expected moves and
// replays are listed explicitly; any pair not listed must be refused.

@Suite("Session (sign-in) machine")
struct SessionMachineTests {
    @Test func everyStateAndEvent() {
        typealias S = SessionState
        let moves: [S: [SessionEvent: S]] = [
            .launching: [.restoreFound: .signedIn, .restoreMissing: .signedOut],
            .signedOut: [.submit: .signingIn],
            .signingIn: [.loginSucceeded: .signedIn, .loginFailed: .signedOut, .unauthorized: .signedOut],
            .signedIn: [.unauthorized: .signedOut, .signOutRequested: .signingOut],
            .signingOut: [.signOutFinished: .signedOut, .unauthorized: .signedOut],
        ]
        let stays: [S: Set<SessionEvent>] = [
            .signedOut: [.unauthorized, .signOutRequested, .signOutFinished],
            .signingIn: [.submit],
            .signedIn: [.loginSucceeded, .restoreFound],
            .signingOut: [.signOutRequested],
        ]
        var checked = 0
        for state in S.allCases {
            for event in SessionEvent.allCases {
                let expected: Step<S> = moves[state]?[event].map { Step<S>.move($0) }
                    ?? (stays[state]?.contains(event) == true ? .stay : .refuse)
                #expect(SessionMachine.transition(state, event) == expected, "\(state) × \(event)")
                checked += 1
            }
        }
        #expect(checked == S.allCases.count * SessionEvent.allCases.count)
    }

    @Test func doubleTapOnSignInSendsOneRequest() {
        var state = SessionState.signedOut
        state = SessionMachine.transition(state, .submit).applied(to: state)
        #expect(state == .signingIn)
        #expect(SessionMachine.transition(state, .submit) == .stay)
    }
}

@Suite("Screen load machine")
struct LoadMachineTests {
    typealias L = LoadState<[Int]>
    static let error = APIError.transport("offline")
    static let states: [L] = [.idle, .loading(previous: nil), .loading(previous: [1]), .loaded([1]), .empty, .failed(error, previous: nil), .failed(error, previous: [2])]
    static let events: [LoadEvent<[Int]>] = [.start, .received([3]), .received([]), .failed(error), .reset]

    static func expected(_ state: L, _ event: LoadEvent<[Int]>) -> Step<L> {
        switch (state, event) {
        case (.idle, .start), (.empty, .start): return .move(.loading(previous: nil))
        case (.idle, .reset): return .stay
        case (.loading, .start): return .stay
        case (.loading, .received([3])): return .move(.loaded([3]))
        case (.loading, .received([])): return .move(.empty)
        case (.loading(previous: nil), .failed): return .move(.failed(error, previous: nil))
        case (.loading(previous: [1]), .failed): return .move(.failed(error, previous: [1]))
        case (.loaded([1]), .start): return .move(.loading(previous: [1]))
        case (.failed(_, previous: nil), .start): return .move(.loading(previous: nil))
        case (.failed(_, previous: [2]), .start): return .move(.loading(previous: [2]))
        case (.loading, .reset), (.loaded, .reset), (.empty, .reset), (.failed, .reset): return .move(.idle)
        default: return .refuse
        }
    }

    @Test(arguments: LoadMachineTests.states)
    func everyEvent(state: L) {
        for event in Self.events {
            #expect(LoadMachine.transition(state, event) == Self.expected(state, event), "\(state) × \(event)")
        }
    }

    @Test func refreshKeepsContentAndOfflineErrorKeepsIt() {
        var s: L = .loaded([1])
        s = LoadMachine.transition(s, .start).applied(to: s)
        #expect(s.value == [1])
        #expect(s.isLoading)
        s = LoadMachine.transition(s, .failed(.transport("x"))).applied(to: s)
        #expect(s.value == [1])
        #expect(s.error?.isOffline == true)
    }

    @Test func notFoundMeansUnavailable() {
        let s: L = .failed(.notFound, previous: nil)
        #expect(s.isUnavailable)
    }
}

@Suite("Submit machine")
struct SubmitMachineTests {
    static let error = APIError.transport("x")
    static let states: [SubmitState] = [.editing, .submitting, .succeeded, .failed(error)]
    static let events: [SubmitEvent] = [.submit, .succeeded, .failed(error), .edit]

    @Test func everyStateAndEvent() {
        let table: [(SubmitState, SubmitEvent, Step<SubmitState>)] = [
            (.editing, .submit, .move(.submitting)), (.editing, .succeeded, .refuse), (.editing, .failed(Self.error), .refuse), (.editing, .edit, .stay),
            (.submitting, .submit, .stay), (.submitting, .succeeded, .move(.succeeded)), (.submitting, .failed(Self.error), .move(.failed(Self.error))), (.submitting, .edit, .refuse),
            (.succeeded, .submit, .stay), (.succeeded, .succeeded, .stay), (.succeeded, .failed(Self.error), .refuse), (.succeeded, .edit, .move(.editing)),
            (.failed(Self.error), .submit, .move(.submitting)), (.failed(Self.error), .succeeded, .refuse), (.failed(Self.error), .failed(Self.error), .refuse), (.failed(Self.error), .edit, .move(.editing)),
        ]
        #expect(table.count == Self.states.count * Self.events.count)
        for (state, event, expected) in table {
            #expect(SubmitMachine.transition(state, event) == expected, "\(state) × \(event)")
        }
    }
}

@Suite("Focus machine")
struct FocusMachineTests {
    typealias P = FocusPhase
    typealias E = FocusEvent

    @Test func everyPhaseAndEvent() {
        let moves: [P: [E: P]] = [
            .idle: [.start: .running],
            .running: [.pause: .paused, .requestAbandon: .confirmingAbandon, .abandon: .abandoned, .complete: .completed, .expire: .expired],
            .paused: [.resume: .running, .requestAbandon: .confirmingAbandon, .abandon: .abandoned, .complete: .completed, .expire: .expired],
            .confirmingAbandon: [.resume: .running, .abandon: .abandoned, .complete: .completed, .expire: .expired],
            .completed: [.start: .running],
            .abandoned: [.start: .running],
            .expired: [.start: .running],
        ]
        let stays: [P: Set<E>] = [
            .running: [.resume],
            .paused: [.pause],
            .confirmingAbandon: [.pause, .requestAbandon],
            .completed: [.complete],
            .abandoned: [.abandon],
            .expired: [.expire],
        ]
        for phase in P.allCases {
            for event in E.allCases {
                let expected: Step<P> = moves[phase]?[event].map { Step<P>.move($0) }
                    ?? (stays[phase]?.contains(event) == true ? .stay : .refuse)
                #expect(FocusMachine.transition(phase, event) == expected, "\(phase) × \(event)")
            }
        }
    }

    @Test func mirrorsServerForServerPhases() {
        // The server's table (api/src/focus/mod.rs) for running/paused/ended × pause/resume/complete/abandon/expire.
        let server: [(P, E, Step<P>)] = [
            (.running, .pause, .move(.paused)), (.paused, .resume, .move(.running)),
            (.paused, .pause, .stay), (.running, .resume, .stay),
            (.completed, .complete, .stay), (.abandoned, .abandon, .stay), (.expired, .expire, .stay),
            (.completed, .pause, .refuse), (.abandoned, .resume, .refuse), (.expired, .complete, .refuse),
            (.completed, .abandon, .refuse), (.abandoned, .complete, .refuse), (.expired, .abandon, .refuse),
        ]
        for (phase, event, expected) in server {
            #expect(FocusMachine.transition(phase, event) == expected)
        }
    }

    @Test func abandonPromptPausesFirst() {
        #expect(FocusMachine.effect(from: .running, event: .requestAbandon) == .pause)
        #expect(FocusMachine.effect(from: .paused, event: .requestAbandon) == nil)
        #expect(FocusMachine.effect(from: .confirmingAbandon, event: .abandon) == .abandon)
        #expect(FocusMachine.effect(from: .confirmingAbandon, event: .resume) == .resume)
        #expect(FocusMachine.effect(from: .completed, event: .pause) == nil)
        #expect(FocusMachine.effect(from: .running, event: .expire) == nil)
    }

    @Test func phaseFromSession() {
        let start = Date(timeIntervalSince1970: 1_000_000)
        #expect(P.of(nil) == .idle)
        #expect(P.of(FocusSession(id: UUID(), plannedMinutes: 25, startedAt: start)) == .running)
        #expect(P.of(FocusSession(id: UUID(), plannedMinutes: 25, startedAt: start, pausedAt: start)) == .paused)
        #expect(P.of(FocusSession(id: UUID(), plannedMinutes: 25, startedAt: start, status: .expired)) == .expired)
    }

    @Test func clockUsesServerSkewAndPauses() {
        let start = Date(timeIntervalSince1970: 1_000_000)
        let s = FocusSession(id: UUID(), plannedMinutes: 25, startedAt: start, pausedSeconds: 60)
        // Device clock 30 s behind the server.
        let device = start.addingTimeInterval(600 - 30)
        let skew = FocusClock.skew(serverNow: start.addingTimeInterval(600), deviceNow: device)
        #expect(skew == 30)
        #expect(FocusClock.elapsed(s, deviceNow: device, skew: skew) == 540)
        #expect(FocusClock.remaining(s, deviceNow: device, skew: skew) == 25 * 60 - 540)
        let paused = FocusSession(id: UUID(), plannedMinutes: 25, startedAt: start, pausedAt: start.addingTimeInterval(120))
        #expect(FocusClock.elapsed(paused, deviceNow: start.addingTimeInterval(3000), skew: 0) == 120)
        #expect(FocusClock.endDate(paused, deviceNow: start, skew: 0) == nil)
        let over = FocusSession(id: UUID(), plannedMinutes: 1, startedAt: start)
        #expect(FocusClock.remaining(over, deviceNow: start.addingTimeInterval(500), skew: 0) == 0)
        #expect(FocusClock.format(65) == "01:05")
        #expect(FocusClock.format(3725) == "1:02:05")
        #expect(FocusClock.format(-5) == "00:00")
    }
}

@Suite("Concern machine (mirror of server rules)")
struct ConcernMachineTests {
    static let controls: [ConcernControl?] = [nil, .mine, .partly, .notMine]

    static func expected(_ status: ConcernStatus, _ action: ConcernAction, _ control: ConcernControl?) -> ConcernStep {
        switch (status, action) {
        case (.open, .act): return [.mine, .partly].contains(control) ? .move(.acted) : .invalid
        case (.open, .release): return [.notMine, .partly].contains(control) ? .move(.released) : .invalid
        case (.open, .reopen), (.acted, .act), (.released, .release): return .stay
        case (.acted, .release), (.released, .act): return .conflict
        case (.acted, .reopen), (.released, .reopen): return .move(.open)
        }
    }

    @Test(arguments: ConcernStatus.allCases)
    func everyActionAndControl(status: ConcernStatus) {
        for action in ConcernAction.allCases {
            for control in Self.controls {
                #expect(ConcernMachine.transition(status, action, control: control) == Self.expected(status, action, control),
                        "\(status) × \(action) × \(String(describing: control))")
            }
        }
    }

    @Test func availableActions() {
        #expect(ConcernMachine.available(.open, control: nil).isEmpty)
        #expect(ConcernMachine.available(.open, control: .mine) == [.act])
        #expect(ConcernMachine.available(.open, control: .partly) == [.act, .release])
        #expect(ConcernMachine.available(.open, control: .notMine) == [.release])
        #expect(ConcernMachine.available(.acted, control: .mine) == [.reopen])
        #expect(ConcernMachine.available(.released, control: .notMine) == [.reopen])
    }
}

@Suite("Evening review flow")
struct EveningMachineTests {
    typealias S = EveningStep
    typealias E = EveningEvent

    static let contexts = [
        EveningContext(hasObstacles: true, allTasksDecided: true),
        EveningContext(hasObstacles: true, allTasksDecided: false),
        EveningContext(hasObstacles: false, allTasksDecided: true),
        EveningContext(hasObstacles: false, allTasksDecided: false),
    ]

    static func expected(_ s: S, _ e: E, _ c: EveningContext) -> Step<S> {
        switch (s, e) {
        case (.obstacles, .next): return .move(.questions)
        case (.questions, .next): return .move(.effort)
        case (.questions, .back): return c.hasObstacles ? .move(.obstacles) : .refuse
        case (.effort, .next): return .move(.decideTasks)
        case (.effort, .back): return .move(.questions)
        case (.decideTasks, .back): return .move(.effort)
        case (.decideTasks, .finish): return c.allTasksDecided ? .move(.finishing) : .refuse
        case (.finishing, .finish): return .stay
        case (.finishing, .saveSucceeded): return .move(.finished)
        case (.finishing, .saveFailed): return .move(.decideTasks)
        case (.finished, .finish), (.finished, .saveSucceeded): return .stay
        default: return .refuse
        }
    }

    @Test(arguments: EveningMachineTests.contexts)
    func everyStepAndEvent(context: EveningContext) {
        for step in S.allCases {
            for event in E.allCases {
                #expect(EveningMachine.transition(step, event, context) == Self.expected(step, event, context), "\(step) × \(event)")
            }
        }
    }

    @Test func firstStepSkipsObstaclesWhenNone() {
        #expect(EveningMachine.first(EveningContext(hasObstacles: false, allTasksDecided: true)) == .questions)
        #expect(EveningMachine.first(EveningContext(hasObstacles: true, allTasksDecided: true)) == .obstacles)
    }
}
