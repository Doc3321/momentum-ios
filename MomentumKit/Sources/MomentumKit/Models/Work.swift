import Foundation

public enum WorkRole: String, Codable, Sendable, Comparable {
    case viewer, member, admin, owner

    private var rank: Int {
        switch self {
        case .viewer: 0
        case .member: 1
        case .admin: 2
        case .owner: 3
        }
    }

    public static func < (lhs: WorkRole, rhs: WorkRole) -> Bool { lhs.rank < rhs.rank }

    /// Members and above can write; viewers only read.
    public var canWrite: Bool { self >= .member }
}

public struct WorkspaceSummary: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var color: String
    public var role: WorkRole
    public var memberCount: Int
    public var boardCount: Int
}

/// What an account sees: everything, or only the work it shares with others.
public enum WorkAudience {
    /// Someone who was added to another person's workspace and has none of their own is here for the shared work.
    public static func isSharedOnly(_ workspaces: [WorkspaceSummary]) -> Bool {
        !workspaces.isEmpty && !workspaces.contains { $0.role == .owner }
    }
}

public struct BoardSummary: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var description: String?
    public var color: String
    public var itemCount: Int
    public var doneCount: Int
    public var archivedAt: Date?
}

public struct BoardInfo: Codable, Equatable, Sendable {
    public var id: UUID
    public var workspaceId: UUID
    public var workspaceName: String
    public var name: String
    public var description: String?
    public var color: String
}

public struct BoardStatus: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var label: String
    public var color: String
    public var position: Int
    public var isDone: Bool
}

public struct BoardGroup: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var color: String
    public var position: Double
}

public struct WorkMember: Codable, Equatable, Identifiable, Sendable {
    public var userId: UUID
    public var displayName: String
    public var username: String?
    public var role: WorkRole

    public var id: UUID { userId }
}

public struct BoardItem: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var groupId: UUID
    public var parentId: UUID?
    public var name: String
    public var statusId: UUID?
    public var priority: Int
    public var startDate: LocalDate?
    public var dueDate: LocalDate?
    public var assigneeIds: [UUID]
    public var updateCount: Int
    public var createdBy: UUID?
    public var completedAt: Date?
    public var waitingOnId: UUID?
    public var waitingSince: Date?

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        groupId = try c.decode(UUID.self, forKey: .groupId)
        parentId = try c.decodeIfPresent(UUID.self, forKey: .parentId)
        name = try c.decode(String.self, forKey: .name)
        statusId = try c.decodeIfPresent(UUID.self, forKey: .statusId)
        priority = try c.decodeIfPresent(Int.self, forKey: .priority) ?? 0
        startDate = try c.decodeIfPresent(LocalDate.self, forKey: .startDate)
        dueDate = try c.decodeIfPresent(LocalDate.self, forKey: .dueDate)
        assigneeIds = try c.decodeIfPresent([UUID].self, forKey: .assigneeIds) ?? []
        updateCount = try c.decodeIfPresent(Int.self, forKey: .updateCount) ?? 0
        createdBy = try c.decodeIfPresent(UUID.self, forKey: .createdBy)
        completedAt = try c.decodeIfPresent(Date.self, forKey: .completedAt)
        waitingOnId = try c.decodeIfPresent(UUID.self, forKey: .waitingOnId)
        waitingSince = try c.decodeIfPresent(Date.self, forKey: .waitingSince)
    }
}

/// `GET /api/work/boards/{id}`.
public struct BoardPayload: Codable, Equatable, Sendable {
    public var board: BoardInfo
    public var role: WorkRole
    public var statuses: [BoardStatus]
    public var groups: [BoardGroup]
    public var members: [WorkMember]
    public var items: [BoardItem]

    /// Top-level items per group, in board order; empty groups are dropped.
    public var sections: [(group: BoardGroup, items: [BoardItem])] {
        let topLevel = items.filter { $0.parentId == nil }
        var result: [(group: BoardGroup, items: [BoardItem])] = []
        for group in groups.sorted(by: { $0.position < $1.position }) {
            let rows = topLevel.filter { $0.groupId == group.id }
            if !rows.isEmpty { result.append((group: group, items: rows)) }
        }
        return result
    }
}

public struct Author: Codable, Equatable, Sendable {
    public var id: UUID?
    public var displayName: String?
}

public struct ItemUpdate: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var author: Author
    public var body: String
    public var createdAt: Date
    public var editedAt: Date?
}

/// `GET /api/work/items/{id}`: the item fields (flattened) plus detail.
public struct ItemDetail: Codable, Equatable, Sendable {
    public var item: BoardItem
    public var boardId: UUID
    public var description: String?
    public var updates: [ItemUpdate]

    enum CodingKeys: String, CodingKey { case boardId, description, updates }

    public init(from decoder: Decoder) throws {
        item = try BoardItem(from: decoder)
        let c = try decoder.container(keyedBy: CodingKeys.self)
        boardId = try c.decode(UUID.self, forKey: .boardId)
        description = try c.decodeIfPresent(String.self, forKey: .description)
        updates = try c.decodeIfPresent([ItemUpdate].self, forKey: .updates) ?? []
    }

    public func encode(to encoder: Encoder) throws {
        try item.encode(to: encoder)
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(boardId, forKey: .boardId)
        try c.encodeIfPresent(description, forKey: .description)
        try c.encode(updates, forKey: .updates)
    }
}

public struct MyWorkItem: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var boardId: UUID
    public var boardName: String
    public var boardColor: String?
    public var workspaceId: UUID
    public var workspaceName: String
    public var statusLabel: String?
    public var statusColor: String?
    public var priority: Int
    public var startDate: LocalDate?
    public var dueDate: LocalDate?
    public var parentName: String?
    public var waitingOnId: UUID?
    public var waitingOnName: String?

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        boardId = try c.decode(UUID.self, forKey: .boardId)
        boardName = try c.decodeIfPresent(String.self, forKey: .boardName) ?? ""
        boardColor = try c.decodeIfPresent(String.self, forKey: .boardColor)
        workspaceId = try c.decode(UUID.self, forKey: .workspaceId)
        workspaceName = try c.decodeIfPresent(String.self, forKey: .workspaceName) ?? ""
        statusLabel = try c.decodeIfPresent(String.self, forKey: .statusLabel)
        statusColor = try c.decodeIfPresent(String.self, forKey: .statusColor)
        priority = try c.decodeIfPresent(Int.self, forKey: .priority) ?? 0
        startDate = try c.decodeIfPresent(LocalDate.self, forKey: .startDate)
        dueDate = try c.decodeIfPresent(LocalDate.self, forKey: .dueDate)
        parentName = try c.decodeIfPresent(String.self, forKey: .parentName)
        waitingOnId = try c.decodeIfPresent(UUID.self, forKey: .waitingOnId)
        waitingOnName = try c.decodeIfPresent(String.self, forKey: .waitingOnName)
    }
}

/// `GET /api/work/my-work`.
///
/// Before December 2026 the endpoint returned a bare array (assigned items).
/// The contract adds `waiting_on_me` and `i_am_waiting_on`, so the response
/// becomes an object; the assigned list is read from `assigned` (or `items`).
/// `supportsWaiting` is false for the legacy shape so the app hides those lists.
public struct MyWork: Codable, Equatable, Sendable {
    public var assigned: [MyWorkItem]
    public var waitingOnMe: [MyWorkItem]
    public var iAmWaitingOn: [MyWorkItem]
    public var supportsWaiting: Bool

    public init(assigned: [MyWorkItem], waitingOnMe: [MyWorkItem] = [], iAmWaitingOn: [MyWorkItem] = [], supportsWaiting: Bool) {
        self.assigned = assigned
        self.waitingOnMe = waitingOnMe
        self.iAmWaitingOn = iAmWaitingOn
        self.supportsWaiting = supportsWaiting
    }

    enum CodingKeys: String, CodingKey { case assigned, items, waitingOnMe, iAmWaitingOn, supportsWaiting }

    public init(from decoder: Decoder) throws {
        if let legacy = try? decoder.singleValueContainer().decode([MyWorkItem].self) {
            self.init(assigned: legacy, supportsWaiting: false)
            return
        }
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let assigned = try c.decodeIfPresent([MyWorkItem].self, forKey: .assigned)
            ?? c.decodeIfPresent([MyWorkItem].self, forKey: .items) ?? []
        let waitingOnMe = try c.decodeIfPresent([MyWorkItem].self, forKey: .waitingOnMe)
        let iAmWaitingOn = try c.decodeIfPresent([MyWorkItem].self, forKey: .iAmWaitingOn)
        let flag = try c.decodeIfPresent(Bool.self, forKey: .supportsWaiting)
        self.init(
            assigned: assigned,
            waitingOnMe: waitingOnMe ?? [],
            iAmWaitingOn: iAmWaitingOn ?? [],
            supportsWaiting: flag ?? (waitingOnMe != nil || iAmWaitingOn != nil)
        )
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(assigned, forKey: .assigned)
        try c.encode(waitingOnMe, forKey: .waitingOnMe)
        try c.encode(iAmWaitingOn, forKey: .iAmWaitingOn)
        try c.encode(supportsWaiting, forKey: .supportsWaiting)
    }
}

/// An action item listed on a meeting note (a board item summary).
public struct ActionItemSummary: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var boardId: UUID?
    public var dueDate: LocalDate?
    public var assigneeIds: [UUID]?
    public var completedAt: Date?
}

public struct MeetingNote: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var workspaceId: UUID?
    public var title: String
    public var body: String?
    public var heldOn: LocalDate?
    public var author: Author?
    public var createdAt: Date?
    public var updatedAt: Date?
    public var actionCount: Int?
    public var actionItems: [ActionItemSummary]?
}

public struct WorkDecision: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var workspaceId: UUID
    public var title: String
    public var decision: String
    public var rationale: String?
    public var decidedOn: LocalDate?
    public var author: Author?
    public var createdAt: Date
    public var updatedAt: Date?
}

/// One row of `GET /api/work/waiting`.
public struct WaitingItem: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var boardId: UUID
    public var boardName: String
    public var workspaceId: UUID
    public var workspaceName: String
    public var dueDate: LocalDate?
    public var waitingOnId: UUID?
    public var waitingOnName: String?
    public var waitingSince: Date?
}

/// `GET /api/work/waiting`: who is waiting on whom (each list bounded by the server).
public struct WaitingLists: Codable, Equatable, Sendable {
    public var waitingOnMe: [WaitingItem]
    public var iAmWaitingOn: [WaitingItem]

    public init(waitingOnMe: [WaitingItem] = [], iAmWaitingOn: [WaitingItem] = []) {
        self.waitingOnMe = waitingOnMe
        self.iAmWaitingOn = iAmWaitingOn
    }
}
