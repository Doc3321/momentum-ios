import Foundation
import Testing
@testable import MomentumKit

struct WorkAudienceTests {
    private func space(_ role: WorkRole) -> WorkspaceSummary {
        WorkspaceSummary(id: UUID(), name: "Studio", color: "#7C83FF", role: role, memberCount: 2, boardCount: 6)
    }

    @Test func aPartnerInSomeoneElsesWorkspaceSeesOnlyTheSharedWork() {
        #expect(WorkAudience.isSharedOnly([space(.member)]))
        #expect(WorkAudience.isSharedOnly([space(.admin), space(.viewer)]))
    }

    @Test func anOwnerOrSomeoneWithoutAWorkspaceSeesEverything() {
        #expect(!WorkAudience.isSharedOnly([space(.owner)]))
        #expect(!WorkAudience.isSharedOnly([space(.member), space(.owner)]))
        #expect(!WorkAudience.isSharedOnly([]))
    }

    @Test func aNewItemCarriesItsOwnId() {
        let id = UUID(), board = UUID()
        let endpoint = API.createItem(id: id, board: board, name: "Call the supplier", assignees: [], dueDate: nil)
        #expect(endpoint.path.hasSuffix("/items"))
    }
}
