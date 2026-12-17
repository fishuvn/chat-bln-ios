import Foundation

// MARK: - Group Role & Visibility Enums

enum GroupRole: String, CaseIterable, Codable, Hashable, Sendable {
    case admin = "ADMIN"
    case deputy = "DEPUTY"
    case member = "MEMBER"

    static func fromServer(_ raw: String?) -> GroupRole {
        switch (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased() {
        case "ADMIN":
            return .admin
        case "DEPUTY":
            return .deputy
        default:
            return .member
        }
    }

    var title: String {
        switch self {
        case .admin:
            return "Trưởng nhóm"
        case .deputy:
            return "Phó nhóm"
        case .member:
            return "Thành viên"
        }
    }

    var iconName: String {
        switch self {
        case .admin:
            return "crown.fill"
        case .deputy:
            return "shield.lefthalf.filled"
        case .member:
            return "person.fill"
        }
    }

    var canManageInviteAndRequests: Bool {
        self == .admin || self == .deputy
    }

    var sortPriority: Int {
        switch self {
        case .admin:
            return 0
        case .deputy:
            return 1
        case .member:
            return 2
        }
    }
}

enum GroupVisibility: String, CaseIterable, Identifiable, Codable, Hashable, Sendable {
    case publicGroup = "PUBLIC"
    case privateGroup = "PRIVATE"

    var id: String { rawValue }

    static func fromServer(_ raw: String?) -> GroupVisibility {
        switch (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased() {
        case "PUBLIC":
            return .publicGroup
        default:
            return .privateGroup
        }
    }

    var title: String {
        switch self {
        case .publicGroup:
            return "Nhóm công khai"
        case .privateGroup:
            return "Nhóm riêng tư"
        }
    }

    var shortTitle: String {
        switch self {
        case .publicGroup:
            return "Công khai"
        case .privateGroup:
            return "Riêng tư"
        }
    }

    var iconName: String {
        switch self {
        case .publicGroup:
            return "globe.americas.fill"
        case .privateGroup:
            return "lock.fill"
        }
    }

    var helperCaption: String {
        switch self {
        case .publicGroup:
            return "Ai có link hoặc mã mời đều có thể tham gia nhóm ngay lập tức."
        case .privateGroup:
            return "Người có link hoặc mã mời cần gửi yêu cầu và chờ Trưởng nhóm / Phó nhóm phê duyệt."
        }
    }
}

// MARK: - Health & Generic Responses

struct HealthResponse: Codable, Hashable, Sendable {
    let status: String
    let message: String?
}

struct LogoutResponse: Codable, Hashable, Sendable {
    let status: String?
}

struct DeleteConversationResponse: Codable, Hashable, Sendable {
    let deleted: Bool?
    let conversationId: Int64?
}

struct UnfriendResponse: Codable, Hashable, Sendable {
    let unfriended: Bool?
    let targetUserId: Int64?
}

struct CancelFriendRequestResponse: Codable, Hashable, Sendable {
    let cancelled: Bool?
    let friendshipId: Int64?
}

struct FriendshipEventDto: Codable, Hashable, Sendable {
    var reactions: [String: String]? = nil
    var messageId: Int64? = nil
    let type: String?
    let actorUserId: Int64?
    let targetUserId: Int64?
    let conversationId: Int64?
}

struct GroupMemberDto: Codable, Identifiable, Hashable, Sendable {
    let id: Int64
    let username: String
    let fullName: String?
    var avatarUrl: String?
    var role: String?
    var isOnline: Bool?
    var presenceStatus: String? = nil
    var lastSeen: String?
    let joinedAt: String?

    var displayName: String {
        let trimmed = fullName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? username : trimmed
    }

    var resolvedRole: GroupRole {
        GroupRole.fromServer(role)
    }

    var isAdmin: Bool {
        resolvedRole == .admin
    }

    var isDeputy: Bool {
        resolvedRole == .deputy
    }
}

// MARK: - Group Management & Invite DTOs

struct UpdateGroupVisibilityRequest: Codable, Hashable, Sendable {
    let groupVisibility: String
}

struct RegenerateInviteCodeResponse: Codable, Hashable, Sendable {
    let conversationId: Int64
    let inviteCode: String
    let groupVisibility: String?
}

struct UpdateGroupMemberRoleRequest: Codable, Hashable, Sendable {
    let role: String
}

struct TransferGroupLeaderRequest: Codable, Hashable, Sendable {
    let newLeaderUserId: Int64
}

struct GroupInvitePreviewResponse: Codable, Hashable, Sendable {
    let conversationId: Int64
    let name: String
    let groupVisibility: String
    let inviteCode: String
    let memberCount: Int?
    var alreadyMember: Bool
    var joinStatus: String

    var resolvedVisibility: GroupVisibility {
        GroupVisibility.fromServer(groupVisibility)
    }

    var isPendingApproval: Bool {
        joinStatus.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() == "PENDING"
    }

    var isAlreadyJoined: Bool {
        alreadyMember || joinStatus.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() == "MEMBER"
    }
}

struct JoinGroupResponse: Codable, Hashable, Sendable {
    let conversationId: Int64
    let name: String?
    let groupVisibility: String?
    let status: String
    let message: String?

    var normalizedStatus: String {
        status.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }
}

struct GroupJoinRequestDto: Codable, Identifiable, Hashable, Sendable {
    let id: Int64
    let conversationId: Int64
    let userId: Int64
    let username: String
    let fullName: String?
    let avatarUrl: String?
    var status: String
    let createdAt: String?

    var displayName: String {
        let trimmed = fullName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? username : trimmed
    }
}

struct DeleteMessagesRequest: Codable, Hashable, Sendable {
    let messageIds: [Int64]
    let mode: String
}

struct DeleteMessagesResponse: Codable, Hashable, Sendable {
    let conversationId: Int64
    let mode: String?
    let deletedIds: [Int64]
    let lastMessage: String?
    let lastMessageSenderName: String?
    let lastMessageSenderUsername: String?
    let lastMessageTime: String?
}

struct APIErrorResponse: Codable, Hashable, Sendable {
    let status: Int?
    let error: String?
    let message: String?
}

struct EmptyRequestBody: Codable, Hashable, Sendable {}

// MARK: - Auth DTOs

struct LoginRequest: Codable, Hashable, Sendable {
    let username: String
    let password: String
}

struct RegisterRequest: Codable, Hashable, Sendable {
    let username: String
    let password: String
    let fullName: String
    let email: String?
    let phone: String?
    let gender: String?
    let dob: String?
    let bio: String?
}

struct AuthResponse: Codable, Hashable, Sendable {
    let id: Int64
    let username: String
    let fullName: String?
    let token: String
    let tokenType: String?
}

struct ForgotPasswordRequestPayload: Codable, Hashable, Sendable {
    let email: String
}

struct ForgotPasswordOtpResponse: Codable, Hashable, Sendable {
    let message: String?
}

struct VerifyPasswordOtpRequest: Codable, Hashable, Sendable {
    let email: String
    let otp: String
}

struct VerifyPasswordOtpResponse: Codable, Hashable, Sendable {
    let verified: Bool?
}

struct ResetPasswordRequestPayload: Codable, Hashable, Sendable {
    let email: String
    let otp: String
    let newPassword: String
}

struct ResetPasswordResponse: Codable, Hashable, Sendable {
    let reset: Bool?
}

// MARK: - User Profile & Search DTOs

struct UserProfileResponse: Codable, Identifiable, Hashable, Sendable {
    let id: Int64
    let username: String
    var fullName: String?
    var email: String?
    var phone: String?
    var gender: String?
    var dob: String?
    var bio: String?
    var avatarUrl: String?
    var isOnline: Bool?
    var presenceStatus: String? = nil
    var lastSeen: String?

    var displayName: String {
        let trimmed = fullName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? username : trimmed
    }
}

struct UpdatePresenceRequest: Codable, Hashable, Sendable {
    let presenceStatus: String
}

struct UpdateProfileRequest: Codable, Hashable, Sendable {
    let fullName: String?
    let email: String?
    let phone: String?
    let gender: String?
    let dob: String?
    let bio: String?
    let avatarUrl: String?
}

struct UserSearchResponse: Codable, Identifiable, Hashable, Sendable {
    let id: Int64
    let username: String
    let fullName: String?
    let avatarUrl: String?
    var isOnline: Bool?
    var presenceStatus: String? = nil
    var isFriend: Bool?
    var friendshipStatus: String?

    var displayName: String {
        let trimmed = fullName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? username : trimmed
    }
}

// MARK: - Conversation DTOs

struct ConversationItemResponse: Codable, Identifiable, Hashable, Sendable {
    let id: Int64
    var name: String?
    let type: String
    var avatarUrl: String?
    var isOnline: Bool?
    var presenceStatus: String? = nil
    let targetUserId: Int64?
    var targetUsername: String?
    var email: String?
    var phone: String?
    var gender: String?
    var dob: String?
    var bio: String?
    var lastSeen: String?
    var lastMessage: String?
    var lastMessageSenderName: String?
    var lastMessageSenderUsername: String?
    var lastMessageTime: String?
    var unreadCount: Int? = nil
    var groupVisibility: String? = nil
    var inviteCode: String? = nil
    var pendingJoinRequestCount: Int? = nil
    var currentUserRole: String? = nil
    var memberCount: Int? = nil
    var members: [GroupMemberDto]? = nil
    var isFriend: Bool? = nil
    var friendshipStatus: String? = nil

    var isGroup: Bool {
        type.uppercased() == "GROUP"
    }

    var resolvedGroupRole: GroupRole {
        GroupRole.fromServer(currentUserRole)
    }

    var resolvedGroupVisibility: GroupVisibility {
        GroupVisibility.fromServer(groupVisibility)
    }

    var isCurrentUserGroupAdmin: Bool {
        resolvedGroupRole == .admin
    }

    var isCurrentUserGroupDeputy: Bool {
        resolvedGroupRole == .deputy
    }

    var canCurrentUserManageGroupRequests: Bool {
        resolvedGroupRole.canManageInviteAndRequests
    }

    var isUnfriendedPrivate: Bool {
        !isGroup && isFriend == false
    }

    var displayName: String {
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !trimmed.isEmpty {
            return trimmed
        }
        if let targetUsername, !targetUsername.isEmpty {
            return targetUsername
        }
        return "Hội thoại #\(id)"
    }
}

struct CreatePrivateConversationRequest: Codable, Hashable, Sendable {
    let targetUserId: Int64
}

struct CreateGroupConversationRequest: Codable, Hashable, Sendable {
    let name: String
    let memberIds: [Int64]
    let groupVisibility: String
}

struct ConversationResponse: Codable, Identifiable, Hashable, Sendable {
    let id: Int64
    let name: String?
    let type: String
    let createdById: Int64?
    let createdAt: String?
    var groupVisibility: String? = nil
    var inviteCode: String? = nil
    var pendingJoinRequestCount: Int? = nil
    var currentUserRole: String? = nil

    var isGroup: Bool {
        type.uppercased() == "GROUP"
    }
}

// MARK: - Message & Upload DTOs

struct SenderDto: Codable, Identifiable, Hashable, Sendable {
    let id: Int64
    let username: String
    let fullName: String?
    let avatarUrl: String?

    var displayName: String {
        let trimmed = fullName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? username : trimmed
    }
}

struct MessageDto: Codable, Identifiable, Hashable, Sendable {
    let id: Int64
    let conversationId: Int64
    let sender: SenderDto
    let content: String
    let attachmentUrl: String?
    let attachmentType: String?
    let attachmentName: String?
    let attachmentSize: String?
    let createdAt: String?
    var clientMessageId: String? = nil
    var replyToId: Int64? = nil
    var reactions: [String: String]? = nil

    var quote: String { "\(sender.displayName) · \(content.prefix(140))" }

    var normalizedAttachmentKind: String {
        (attachmentType ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }

    var isAutoAttachmentCaption: Bool {
        guard let attachmentName, !attachmentName.isEmpty else { return false }
        let candidates = [
            "[Hình ảnh] \(attachmentName)",
            "[Video] \(attachmentName)",
            "[Tệp] \(attachmentName)"
        ]
        return candidates.contains(content.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}

struct MessageHistoryResponse: Codable, Hashable, Sendable {
    let conversationId: Int64
    let conversationType: String?
    let messages: [MessageDto]
    let size: Int
    let hasMore: Bool
    let oldestMessageId: Int64?
    var seenThroughId: Int64? = nil

    func withRealtime(_ current: [MessageDto], initialIDs: Set<Int64>) -> [MessageDto] {
        var seen = Set(messages.map(\.id))
        let arrivals = current.filter { !initialIDs.contains($0.id) && seen.insert($0.id).inserted }
        return (messages + arrivals).sorted { $0.id < $1.id }
    }
}

struct ChatDraft: Codable, Equatable, Sendable {
    var text = ""
    var replyToId: Int64?
}

struct PendingMessage: Codable, Identifiable, Sendable {
    let room: Int64
    let request: SendMessageRequest
    var error: String? = nil
    var id: String { request.clientMessageId }

    enum CodingKeys: String, CodingKey { case room, request }
}

struct ComposerCache: Codable, Sendable {
    var drafts: [Int64: ChatDraft] = [:]
    var pending: [PendingMessage] = []

    func restored() throws -> ComposerCache {
        guard drafts.allSatisfy({ $0.key > 0 && ($0.value.replyToId ?? 1) > 0 }),
              pending.allSatisfy({ $0.room > 0 && !$0.request.content.isEmpty && UUID(uuidString: $0.id) != nil }),
              Set(pending.map(\.id)).count == pending.count else { throw CocoaError(.fileReadCorruptFile) }
        var result = self
        for index in result.pending.indices { result.pending[index].error = "Chưa xác nhận gửi" }
        return result
    }
}

struct SendMessageRequest: Codable, Hashable, Sendable {
    let content: String
    let attachmentUrl: String?
    let attachmentType: String?
    let attachmentName: String?
    let attachmentSize: String?
    let replyToId: Int64?
    let clientMessageId: String

    init(
        content: String,
        attachmentUrl: String? = nil,
        attachmentType: String? = nil,
        attachmentName: String? = nil,
        attachmentSize: String? = nil,
        replyToId: Int64? = nil,
        clientMessageId: String = UUID().uuidString
    ) {
        self.content = content
        self.attachmentUrl = attachmentUrl
        self.attachmentType = attachmentType
        self.attachmentName = attachmentName
        self.attachmentSize = attachmentSize
        self.replyToId = replyToId
        self.clientMessageId = clientMessageId
    }
}

struct UploadResponse: Codable, Hashable, Sendable {
    let url: String
    let fileName: String
    let fileSize: String
    let contentType: String
    let kind: String
}

// MARK: - Friends & Realtime Presence DTOs

struct FriendResponse: Codable, Identifiable, Hashable, Sendable {
    let id: Int64
    let username: String
    let fullName: String?
    var avatarUrl: String?
    var isOnline: Bool?
    var presenceStatus: String? = nil
    var lastSeen: String?

    var displayName: String {
        let trimmed = fullName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? username : trimmed
    }
}

struct FriendshipResponse: Codable, Identifiable, Hashable, Sendable {
    let id: Int64
    let requesterId: Int64
    let requesterUsername: String?
    let requesterFullName: String?
    let requesterAvatarUrl: String?
    let addresseeId: Int64
    let addresseeUsername: String?
    let addresseeFullName: String?
    let addresseeAvatarUrl: String?
    var status: String
    let createdAt: String?

    var requesterDisplayName: String {
        let trimmed = requesterFullName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !trimmed.isEmpty { return trimmed }
        if let requesterUsername, !requesterUsername.isEmpty { return requesterUsername }
        return "Người dùng #\(requesterId)"
    }

    var addresseeDisplayName: String {
        let trimmed = addresseeFullName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !trimmed.isEmpty { return trimmed }
        if let addresseeUsername, !addresseeUsername.isEmpty { return addresseeUsername }
        return "Người nhận #\(addresseeId)"
    }
}

struct SendFriendRequestPayload: Codable, Hashable, Sendable {
    let targetUserId: Int64
}

struct PresenceEvent: Codable, Hashable, Sendable {
    let userId: Int64
    let username: String
    let isOnline: Bool?
    let presenceStatus: String?
    let lastSeen: String?
}

struct StompFrame: Sendable {
    let command: String
    let headers: [String: String]
    let body: String

    static func topics(for username: String) -> [String] {
        ["/topic/presence", "/topic/users/\(username)", "/topic/users/\(username)/deletions",
         "/topic/friendships/\(username)"]
    }

    func serialize() -> String {
        var lines: [String] = [command]
        for (key, value) in headers.sorted(by: { $0.key < $1.key }) {
            lines.append("\(key):\(value)")
        }
        let headerSection = lines.joined(separator: "\n")
        return "\(headerSection)\n\n\(body)\u{0000}"
    }

    static func parseFrames(from rawChunk: String) -> (frames: [StompFrame], remainder: String) {
        let normalized = rawChunk.replacingOccurrences(of: "\r\n", with: "\n")
        let parts = normalized.components(separatedBy: "\u{0000}")
        guard parts.count > 1 else {
            let trimmed = normalized.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                return ([], "")
            }
            return ([], normalized)
        }

        var parsed: [StompFrame] = []
        for index in 0..<(parts.count - 1) {
            let rawFrame = parts[index].trimmingCharacters(in: CharacterSet(charactersIn: "\n"))
            if rawFrame.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                continue
            }

            let sections = rawFrame.components(separatedBy: "\n\n")
            let headerLines = (sections.first ?? "").components(separatedBy: "\n")
            guard let command = headerLines.first?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !command.isEmpty else {
                continue
            }

            var headers: [String: String] = [:]
            for line in headerLines.dropFirst() {
                guard let colonIndex = line.firstIndex(of: ":") else { continue }
                let key = String(line[..<colonIndex])
                let val = String(line[line.index(after: colonIndex)...])
                if headers[key] == nil {
                    headers[key] = val
                }
            }

            let body = sections.dropFirst().joined(separator: "\n\n")
            parsed.append(StompFrame(command: command, headers: headers, body: body))
        }

        let trailing = parts.last ?? ""
        let cleanRemainder = trailing.trimmingCharacters(in: CharacterSet(charactersIn: "\n")).isEmpty ? "" : trailing
        return (parsed, cleanRemainder)
    }
}
