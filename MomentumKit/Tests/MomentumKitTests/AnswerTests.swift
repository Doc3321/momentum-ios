import Foundation
import Testing
@testable import MomentumKit

private func item(_ n: Int) -> WaitingItem {
    let id = UUID(uuidString: "0191f2a4-7777-7000-8000-00000000000\(n)")!
    return WaitingItem(id: id, name: "Item \(n)", boardId: UUID(), boardName: "Board", workspaceId: UUID(), workspaceName: "Studio",
                       dueDate: nil, waitingOnId: nil, waitingOnName: nil, waitingSince: nil)
}

private func venture(_ name: String, _ status: VentureStatus = .active) -> Venture {
    Venture(projectId: UUID(), name: name, color: nil, notes: nil, status: status, nextStep: nil, owner: nil, deadline: nil,
            openTasks: 0, doneTasks: 0, overdueTasks: 0, nextDue: nil)
}

@Suite("Answer machine")
struct AnswerMachineTests {
    static let one = Answer(item: item(1), kind: .approve)
    static let two = Answer(item: item(2), kind: .giveBack(note: "Smaller"))
    static let error = APIError.transport("offline")

    @Test func everyStateAndEvent() {
        typealias S = AnswerState
        let (a, b, e) = (Self.one, Self.two, Self.error)
        let states: [S] = [.idle, .held(a), .sending(a), .failed(a, e)]
        let events: [AnswerEvent] = [.choose(a), .choose(b), .undo, .windowEnded, .sent, .failed(e), .retry]
        let expected: [[Step<S>]] = [
            [.move(.held(a)), .move(.held(b)), .stay, .stay, .refuse, .refuse, .refuse],
            [.stay, .refuse, .move(.idle), .move(.sending(a)), .refuse, .refuse, .refuse],
            [.stay, .refuse, .refuse, .stay, .move(.idle), .move(.failed(a, e)), .stay],
            [.refuse, .refuse, .move(.idle), .stay, .refuse, .stay, .move(.sending(a))],
        ]
        for (i, state) in states.enumerated() {
            for (j, event) in events.enumerated() {
                #expect(AnswerMachine.transition(state, event) == expected[i][j], "\(state) × \(event)")
            }
        }
    }

    @Test func returnGoesBackToWhoAsked() {
        let me = UUID(), asker = UUID()
        #expect(Self.two.nextWaitingOn(createdBy: asker, me: me) == asker)
        #expect(Self.two.nextWaitingOn(createdBy: me, me: me) == nil)
        #expect(Self.two.nextWaitingOn(createdBy: nil, me: me) == nil)
        #expect(Self.one.nextWaitingOn(createdBy: asker, me: me) == nil)
    }

    @Test func laterMovesToTheEndAndTheAnsweredOneIsHidden() {
        let items = [item(1), item(2), item(3)]
        let ids = { (list: [WaitingItem]) in list.map(\.name) }
        #expect(ids(DecisionQueue.order(items, answering: nil, later: [])) == ["Item 1", "Item 2", "Item 3"])
        #expect(ids(DecisionQueue.order(items, answering: nil, later: [item(1).id])) == ["Item 2", "Item 3", "Item 1"])
        #expect(ids(DecisionQueue.order(items, answering: item(2).id, later: [item(3).id, item(1).id])) == ["Item 3", "Item 1"])
        #expect(DecisionQueue.order([], answering: nil, later: [item(1).id]).isEmpty)
    }
}

@Suite("Venture in a sentence")
struct VentureMatcherTests {
    let ventures = [venture("Harbor Security"), venture("Zorem"), venture("Go"), venture("Old", .done), venture("Harbor")]

    @Test func matching() {
        #expect(VentureMatcher.match("Check the zorem payment page", in: ventures)?.name == "Zorem")
        #expect(VentureMatcher.match("Call Harbor Security about the pilot", in: ventures)?.name == "Harbor Security")
        #expect(VentureMatcher.match("לבדוק את Zorem היום", in: ventures)?.name == "Zorem")
        #expect(VentureMatcher.match("Zoremish idea", in: ventures) == nil)
        #expect(VentureMatcher.match("Old plan", in: ventures) == nil)
        #expect(VentureMatcher.match("Let's go", in: ventures)?.name == "Go")
        #expect(VentureMatcher.match("", in: ventures) == nil)
    }
}
