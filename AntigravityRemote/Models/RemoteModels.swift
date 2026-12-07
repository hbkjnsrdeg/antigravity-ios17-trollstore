import Foundation

enum SessionStatus: String, Codable, Equatable {
    case idle
    case running
    case waitingApproval = "waiting_approval"
    case errored

    var displayText: String {
        switch self {
        case .idle: return "空闲"
        case .running: return "执行中"
        case .waitingApproval: return "待审批"
        case .errored: return "异常"
        }
    }
}

struct RemoteSession: Identifiable, Codable, Equatable {
    let id: String
    var title: String
    var workspace: String
    var model: String
    var status: SessionStatus
    var lastPreview: String
    var updatedAt: Date

    init(
        id: String = UUID().uuidString,
        title: String,
        workspace: String = "~/workspace",
        model: String = "default",
        status: SessionStatus = .idle,
        lastPreview: String = "",
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.workspace = workspace
        self.model = model
        self.status = status
        self.lastPreview = lastPreview
        self.updatedAt = updatedAt
    }
}

enum MessageRole: String, Codable, Equatable {
    case user
    case assistant
    case system
}

enum ToolCallStatus: String, Codable, Equatable {
    case running
    case completed
    case failed
}

struct ToolCallItem: Identifiable, Codable, Equatable {
    let id: String
    var name: String
    var summary: String
    var arguments: String
    var output: String
    var status: ToolCallStatus
}

enum ApprovalStatus: String, Codable, Equatable {
    case pending
    case approved
    case rejected
}

struct ApprovalRequest: Identifiable, Codable, Equatable {
    let id: String
    var toolName: String
    var description: String
    var commandOrDiff: String
    var status: ApprovalStatus
}

struct ChatMessage: Identifiable, Codable, Equatable {
    let id: String
    var role: MessageRole
    var content: String
    var thinking: String
    var toolCalls: [ToolCallItem]
    var approval: ApprovalRequest?
    var timestamp: Date
    var isStreaming: Bool

    init(
        id: String = UUID().uuidString,
        role: MessageRole,
        content: String,
        thinking: String = "",
        toolCalls: [ToolCallItem] = [],
        approval: ApprovalRequest? = nil,
        timestamp: Date = Date(),
        isStreaming: Bool = false
    ) {
        self.id = id
        self.role = role
        self.content = content
        self.thinking = thinking
        self.toolCalls = toolCalls
        self.approval = approval
        self.timestamp = timestamp
        self.isStreaming = isStreaming
    }
}

struct FileDiffItem: Identifiable, Codable, Equatable {
    let id: String
    var path: String
    var status: String
    var additions: Int
    var deletions: Int
    var patch: String
}

struct StreamEventEnvelope: Decodable {
    let type: String
    let messageId: String?
    let delta: String?
    let toolCall: ToolCallItem?
    let toolId: String?
    let outputChunk: String?
    let approval: ApprovalRequest?
    let status: SessionStatus?
    let errorMessage: String?
}
