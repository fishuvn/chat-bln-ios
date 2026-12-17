import Foundation
import Observation
import CryptoKit

enum MainAppTab: Hashable, Sendable {
    case conversations
    case contacts
    case requests
    case profile
}

enum UserFriendshipRelation: Equatable, Sendable {
    case friend
    case sentPending
    case receivedPending(friendshipId: Int64)
    case none
}

@MainActor
@Observable
final class ChatStoreViewModel {
    let settings: AppSettings
    let apiClient: APIClient
    private let stompClient: StompWebSocketClient

    var selectedTab: MainAppTab = .conversations
    var navigationPath: [ConversationItemResponse] = []

    var conversations: [ConversationItemResponse] = []
    var messagesByConversation: [Int64: [MessageDto]] = [:]
    var groupMembersByConversation: [Int64: [GroupMemberDto]] = [:]
    var groupJoinRequestsByConversation: [Int64: [GroupJoinRequestDto]] = [:]
    var hasMoreByConversation: [Int64: Bool] = [:]
    var oldestMessageIdByConversation: [Int64: Int64] = [:]
    var unreadCountByConversation: [Int64: Int] = [:]
    var seenThrough: [Int64: Int64] = [:]
    private(set) var drafts: [Int64: ChatDraft] = [:]
    private(set) var pending: [PendingMessage] = []
    @ObservationIgnored private var composerFile: URL?
    @ObservationIgnored private var draftSave: Task<Void, Never>?

    var friends: [FriendResponse] = []
    var receivedRequests: [FriendshipResponse] = []
    var sentRequests: [FriendshipResponse] = []

    var isRealtimeConnected: Bool = false
    var isLoadingConversations: Bool = false
    var isLoadingFriends: Bool = false
    var isLoadingRequests: Bool = false
    var loadingMessagesConversationIds: Set<Int64> = []
    private(set) var uploads: [Int64: (id: UUID, draft: ChatDraft)] = [:]
    var errorBanner: String?

    private(set) var currentUsername: String = ""
    private var activeConversationId: Int64?

    init(settings: AppSettings, apiClient: APIClient) {
        self.settings = settings
        self.apiClient = apiClient
        self.stompClient = StompWebSocketClient(settings: settings)
        wireRealtimeCallbacks()
    }

    var totalUnreadMessages: Int {
        unreadCountByConversation.values.reduce(0, +)
    }

    private func restoreComposers() {
        guard let user = settings.cachedUser else { return }
        let scope = "\(settings.normalizedBaseURL)|\(user.id)|\(user.username)"
        let name = SHA256.hash(data: Data(scope.utf8)).map { String(format: "%02x", $0) }.joined()
        let folder = URL.applicationSupportDirectory.appending(path: "Composers", directoryHint: .isDirectory)
        let file = folder.appending(path: name)
        guard file != composerFile else { return }
        flushComposers()
        drafts = [:]
        pending = []
        composerFile = nil
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var directory = folder
            var flags = URLResourceValues()
            flags.isExcludedFromBackup = true
            try directory.setResourceValues(flags)
            if FileManager.default.fileExists(atPath: file.path) {
                let cache = try JSONDecoder().decode(ComposerCache.self, from: Data(contentsOf: file)).restored()
                drafts = cache.drafts
                pending = cache.pending
            }
            composerFile = file
        } catch { errorBanner = "Không thể khôi phục tin chưa gửi trên thiết bị." }
    }

    func flushComposers() {
        draftSave?.cancel()
        draftSave = nil
        guard let file = composerFile else { return }
        do {
            var saved = drafts
            for (room, upload) in uploads where saved[room] == nil && upload.draft != ChatDraft() {
                saved[room] = upload.draft
            }
            if saved.isEmpty && pending.isEmpty {
                if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
            } else {
                let data = try JSONEncoder().encode(ComposerCache(drafts: saved, pending: pending))
                try data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            }
        } catch { errorBanner = "Không thể lưu tin chưa gửi trên thiết bị." }
    }

    func setDraft(_ room: Int64, _ draft: ChatDraft) {
        if draft == ChatDraft() { drafts.removeValue(forKey: room) }
        else { drafts[room] = draft }
        draftSave?.cancel()
        draftSave = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(180)) } catch { return }
            self?.flushComposers()
        }
    }

    func dismissPending(_ item: PendingMessage) {
        pending.removeAll { $0.id == item.id }
        flushComposers()
    }

    func bootstrapSession(token: String, currentUsername: String) async {
        restoreComposers()
        self.currentUsername = currentUsername
        for topic in StompFrame.topics(for: currentUsername) {
            stompClient.subscribe(topic: topic)
        }
        stompClient.connect(token: token)

        async let conversationsLoad: Void = loadConversations()
        async let friendsLoad: Void = loadFriends()
        async let requestsLoad: Void = loadFriendRequests()
        _ = await (conversationsLoad, friendsLoad, requestsLoad)
    }

    func setUserPresenceMode(_ mode: UserPresenceMode) async {
        settings.presenceMode = mode
        if !isRealtimeConnected {
            reconnectRealtimeIfAuthenticated()
        }
        _ = try? await apiClient.updateMyPresence(status: mode.rawValue)
    }

    func reconnectRealtimeIfAuthenticated() {
        guard let token = KeychainService.readToken(), !token.isEmpty, !currentUsername.isEmpty else {
            return
        }
        stompClient.disconnect()
        for topic in StompFrame.topics(for: currentUsername) {
            stompClient.subscribe(topic: topic)
        }
        stompClient.connect(token: token)
    }

    func resetSession(discardLocal: Bool = false) {
        if discardLocal {
            uploads = [:]
            drafts = [:]
            pending = []
        }
        flushComposers()
        composerFile = nil
        drafts = [:]
        uploads = [:]
        stompClient.disconnect()
        conversations = []
        messagesByConversation = [:]
        groupMembersByConversation = [:]
        groupJoinRequestsByConversation = [:]
        hasMoreByConversation = [:]
        oldestMessageIdByConversation = [:]
        unreadCountByConversation = [:]
        seenThrough = [:]
        pending = []
        friends = []
        receivedRequests = []
        sentRequests = []
        navigationPath = []
        selectedTab = .conversations
        activeConversationId = nil
        currentUsername = ""
        isRealtimeConnected = false
        errorBanner = nil
    }

    // MARK: - Conversations & Group Management

    func loadConversations() async {
        isLoadingConversations = true
        defer { isLoadingConversations = false }

        do {
            let fetched = try await apiClient.getConversations()
            conversations = fetched
            unreadCountByConversation = Dictionary(uniqueKeysWithValues: fetched.map { ($0.id, $0.unreadCount ?? 0) })
            for item in fetched where item.isGroup {
                if let embedded = item.members, !embedded.isEmpty {
                    groupMembersByConversation[item.id] = embedded
                }
            }
            errorBanner = nil
        } catch {
            if conversations.isEmpty {
                errorBanner = error.localizedDescription
            }
        }
    }

    func openConversation(_ conversation: ConversationItemResponse) {
        selectedTab = .conversations
        navigationPath = [conversation]
    }

    func startOrOpenPrivateChat(with friend: FriendResponse) async -> ConversationItemResponse? {
        if let existing = conversations.first(where: { !$0.isGroup && $0.targetUserId == friend.id }) {
            openConversation(existing)
            return existing
        }

        do {
            let created = try await apiClient.createPrivateConversation(targetUserId: friend.id)
            await loadConversations()
            if let matched = conversations.first(where: { $0.id == created.id }) {
                openConversation(matched)
                return matched
            }
            let synthesized = ConversationItemResponse(
                id: created.id,
                name: friend.displayName,
                type: created.type,
                avatarUrl: friend.avatarUrl,
                isOnline: friend.isOnline,
                targetUserId: friend.id,
                targetUsername: friend.username,
                email: nil,
                phone: nil,
                gender: nil,
                dob: nil,
                bio: nil,
                lastSeen: friend.lastSeen,
                lastMessage: nil,
                lastMessageSenderName: nil,
                lastMessageSenderUsername: nil,
                lastMessageTime: created.createdAt
            )
            conversations.insert(synthesized, at: 0)
            openConversation(synthesized)
            return synthesized
        } catch {
            errorBanner = error.localizedDescription
            return nil
        }
    }

    func createGroupChat(
        name: String,
        memberIds: [Int64],
        visibility: GroupVisibility = .privateGroup
    ) async -> ConversationItemResponse? {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            errorBanner = "Vui lòng nhập tên nhóm trò chuyện."
            return nil
        }

        do {
            let created = try await apiClient.createGroupConversation(
                name: trimmedName,
                memberIds: memberIds,
                groupVisibility: visibility.rawValue
            )
            await loadConversations()
            if let matched = conversations.first(where: { $0.id == created.id }) {
                openConversation(matched)
                return matched
            }
            let synthesized = ConversationItemResponse(
                id: created.id,
                name: created.name ?? trimmedName,
                type: "GROUP",
                avatarUrl: nil,
                isOnline: nil,
                targetUserId: nil,
                targetUsername: nil,
                email: nil,
                phone: nil,
                gender: nil,
                dob: nil,
                bio: nil,
                lastSeen: nil,
                lastMessage: nil,
                lastMessageSenderName: nil,
                lastMessageSenderUsername: nil,
                lastMessageTime: created.createdAt,
                groupVisibility: created.groupVisibility ?? visibility.rawValue,
                inviteCode: created.inviteCode,
                pendingJoinRequestCount: 0,
                currentUserRole: created.currentUserRole ?? GroupRole.admin.rawValue,
                memberCount: memberIds.count + 1
            )
            conversations.insert(synthesized, at: 0)
            openConversation(synthesized)
            return synthesized
        } catch {
            errorBanner = error.localizedDescription
            return nil
        }
    }

    func conversation(for id: Int64) -> ConversationItemResponse? {
        conversations.first(where: { $0.id == id })
    }

    func deleteConversation(conversationId: Int64) async throws {
        _ = try await apiClient.deleteConversation(conversationId: conversationId)
        removeConversation(conversationId)
    }

    private func removeConversation(_ conversationId: Int64) {
        conversations.removeAll { $0.id == conversationId }
        messagesByConversation.removeValue(forKey: conversationId)
        groupMembersByConversation.removeValue(forKey: conversationId)
        groupJoinRequestsByConversation.removeValue(forKey: conversationId)
        hasMoreByConversation.removeValue(forKey: conversationId)
        oldestMessageIdByConversation.removeValue(forKey: conversationId)
        unreadCountByConversation.removeValue(forKey: conversationId)
        seenThrough.removeValue(forKey: conversationId)
        drafts.removeValue(forKey: conversationId)
        uploads.removeValue(forKey: conversationId)
        pending.removeAll { $0.room == conversationId }
        flushComposers()
        if activeConversationId == conversationId {
            activeConversationId = nil
        }
        navigationPath.removeAll { $0.id == conversationId }
    }

    func updateGroupVisibility(conversationId: Int64, visibility: GroupVisibility) async throws {
        let updated = try await apiClient.updateGroupVisibility(
            conversationId: conversationId,
            groupVisibility: visibility.rawValue
        )
        if let idx = conversations.firstIndex(where: { $0.id == conversationId }) {
            conversations[idx].groupVisibility = updated.groupVisibility ?? visibility.rawValue
            if let code = updated.inviteCode, !code.isEmpty {
                conversations[idx].inviteCode = code
            }
        }
        await loadConversations()
        if visibility == .privateGroup {
            await loadGroupJoinRequests(conversationId: conversationId)
        }
    }

    @discardableResult
    func regenerateGroupInviteCode(conversationId: Int64) async throws -> String {
        let res = try await apiClient.regenerateGroupInviteCode(conversationId: conversationId)
        if let idx = conversations.firstIndex(where: { $0.id == conversationId }) {
            conversations[idx].inviteCode = res.inviteCode
            if let vis = res.groupVisibility {
                conversations[idx].groupVisibility = vis
            }
        }
        return res.inviteCode
    }

    func updateGroupMemberRole(
        conversationId: Int64,
        targetUserId: Int64,
        role: GroupRole
    ) async throws {
        let updatedMembers = try await apiClient.updateGroupMemberRole(
            conversationId: conversationId,
            targetUserId: targetUserId,
            role: role.rawValue
        )
        applyUpdatedGroupMembers(updatedMembers, for: conversationId)
    }

    func transferGroupLeadership(conversationId: Int64, newLeaderUserId: Int64) async throws {
        let updatedMembers = try await apiClient.transferGroupLeader(
            conversationId: conversationId,
            newLeaderUserId: newLeaderUserId
        )
        applyUpdatedGroupMembers(updatedMembers, for: conversationId)
        groupJoinRequestsByConversation.removeValue(forKey: conversationId)
        if let idx = conversations.firstIndex(where: { $0.id == conversationId }) {
            conversations[idx].currentUserRole = GroupRole.member.rawValue
            conversations[idx].pendingJoinRequestCount = 0
        }
        await loadConversations()
    }

    func previewGroupInvite(rawInput: String) async throws -> GroupInvitePreviewResponse {
        guard let code = GroupInviteLinkParser.extractInviteCode(from: rawInput) else {
            throw APIClientError.serverError(
                statusCode: 400,
                message: "Vui lòng nhập link mời hợp lệ (ví dụ https://chat-bln.fishu.io.vn/join/grp_xxx) hoặc mã mời."
            )
        }
        return try await apiClient.previewGroupInvite(inviteCode: code)
    }

    func joinGroupByInvite(inviteCode: String) async throws -> JoinGroupResponse {
        guard let cleanCode = GroupInviteLinkParser.extractInviteCode(from: inviteCode) else {
            throw APIClientError.serverError(statusCode: 400, message: "Mã mời nhóm không hợp lệ.")
        }
        let response = try await apiClient.joinGroupByInvite(inviteCode: cleanCode)
        if response.normalizedStatus == "JOINED" || response.normalizedStatus == "ALREADY_MEMBER" {
            await loadConversations()
        }
        return response
    }

    func loadGroupJoinRequests(conversationId: Int64) async {
        guard let conv = conversation(for: conversationId),
              conv.isGroup,
              conv.canCurrentUserManageGroupRequests else {
            return
        }
        do {
            let list = try await apiClient.getGroupJoinRequests(conversationId: conversationId)
            let pendingOnly = list.filter { $0.status.uppercased() == "PENDING" }
            groupJoinRequestsByConversation[conversationId] = pendingOnly
            if let idx = conversations.firstIndex(where: { $0.id == conversationId }) {
                conversations[idx].pendingJoinRequestCount = pendingOnly.count
            }
        } catch {
            // Bỏ qua nếu người dùng vừa đổi vai trò không còn quyền xem danh sách duyệt
        }
    }

    func approveGroupJoinRequest(conversationId: Int64, requestId: Int64) async throws {
        _ = try await apiClient.approveGroupJoinRequest(
            conversationId: conversationId,
            requestId: requestId
        )
        removeCachedJoinRequest(conversationId: conversationId, requestId: requestId)
        async let membersReload: Void = loadConversationMembers(conversationId: conversationId)
        async let conversationsReload: Void = loadConversations()
        _ = await (membersReload, conversationsReload)
    }

    func rejectGroupJoinRequest(conversationId: Int64, requestId: Int64) async throws {
        _ = try await apiClient.rejectGroupJoinRequest(
            conversationId: conversationId,
            requestId: requestId
        )
        removeCachedJoinRequest(conversationId: conversationId, requestId: requestId)
    }

    private func removeCachedJoinRequest(conversationId: Int64, requestId: Int64) {
        if var existing = groupJoinRequestsByConversation[conversationId] {
            existing.removeAll { $0.id == requestId }
            groupJoinRequestsByConversation[conversationId] = existing
            if let idx = conversations.firstIndex(where: { $0.id == conversationId }) {
                conversations[idx].pendingJoinRequestCount = existing.count
            }
        }
    }

    private func applyUpdatedGroupMembers(_ members: [GroupMemberDto], for conversationId: Int64) {
        groupMembersByConversation[conversationId] = members
        if let idx = conversations.firstIndex(where: { $0.id == conversationId }) {
            conversations[idx].members = members
            conversations[idx].memberCount = members.count
            if let me = members.first(where: { $0.username.lowercased() == currentUsername.lowercased() }),
               let myRole = me.role {
                conversations[idx].currentUserRole = myRole
            }
        }
    }

    func deleteMessages(
        conversationId: Int64,
        messageIds: [Int64],
        mode: String
    ) async throws {
        let res = try await apiClient.deleteMessages(
            conversationId: conversationId,
            messageIds: messageIds,
            mode: mode
        )
        handleIncomingMessageDeletion(res)
    }

    // MARK: - Messages & Attachments

    func enterChatRoom(conversationId: Int64) async {
        activeConversationId = conversationId
        if let conv = conversation(for: conversationId), conv.isGroup {
            Task {
                await loadConversationMembers(conversationId: conversationId)
                if self.conversation(for: conversationId)?.canCurrentUserManageGroupRequests == true {
                    await loadGroupJoinRequests(conversationId: conversationId)
                }
            }
        }
        await loadInitialMessages(conversationId: conversationId)
    }

    func loadConversationMembers(conversationId: Int64) async {
        do {
            let members = try await apiClient.getConversationMembers(conversationId: conversationId)
            applyUpdatedGroupMembers(members, for: conversationId)
        } catch {
            // Giữ danh sách sẵn có nếu mất mạng tạm thời
        }
    }

    func leaveChatRoom(conversationId: Int64) {
        if activeConversationId == conversationId {
            activeConversationId = nil
        }
    }

    func loadInitialMessages(conversationId: Int64) async {
        loadingMessagesConversationIds.insert(conversationId)
        defer { loadingMessagesConversationIds.remove(conversationId) }

        do {
            let initialIDs = Set((messagesByConversation[conversationId] ?? []).map(\.id))
            let history = try await apiClient.getMessages(conversationId: conversationId, limit: 30)
            guard activeConversationId == conversationId else { return }
            let merged = history.withRealtime(messagesByConversation[conversationId] ?? [], initialIDs: initialIDs)
            messagesByConversation[conversationId] = merged
            seenThrough[conversationId] = max(seenThrough[conversationId] ?? 0, history.seenThroughId ?? 0)
            for message in merged where message.clientMessageId != nil { acknowledge(message) }
            hasMoreByConversation[conversationId] = history.hasMore
            if let oldest = history.oldestMessageId {
                oldestMessageIdByConversation[conversationId] = oldest
            } else {
                oldestMessageIdByConversation.removeValue(forKey: conversationId)
            }
        } catch {
            errorBanner = error.localizedDescription
        }
    }

    func loadOlderMessages(conversationId: Int64) async {
        guard hasMoreByConversation[conversationId] == true,
              let oldestId = oldestMessageIdByConversation[conversationId],
              !loadingMessagesConversationIds.contains(conversationId) else {
            return
        }

        loadingMessagesConversationIds.insert(conversationId)
        defer { loadingMessagesConversationIds.remove(conversationId) }

        do {
            let history = try await apiClient.getMessages(
                conversationId: conversationId,
                before: oldestId,
                limit: 30
            )
            var current = messagesByConversation[conversationId] ?? []
            let existingIds = Set(current.map(\.id))
            let newOlder = history.messages.filter { !existingIds.contains($0.id) }
            current.insert(contentsOf: newOlder, at: 0)
            messagesByConversation[conversationId] = current
            hasMoreByConversation[conversationId] = history.hasMore
            if let nextOldest = history.oldestMessageId {
                oldestMessageIdByConversation[conversationId] = nextOldest
            } else {
                oldestMessageIdByConversation.removeValue(forKey: conversationId)
            }
        } catch {
            errorBanner = error.localizedDescription
        }
    }

    private func updateReactions(_ room: Int64, _ id: Int64, _ values: [String: String]) {
        guard let index = messagesByConversation[room]?.firstIndex(where: { $0.id == id }) else { return }
        messagesByConversation[room]?[index].reactions = values
    }

    func react(_ message: MessageDto, emoji: String) async {
        guard let user = settings.cachedUser else { return }
        do {
            let value = message.reactions?[String(user.id)] == emoji ? "" : emoji
            let values = try await apiClient.react(message.conversationId, messageId: message.id, emoji: value)
            updateReactions(message.conversationId, message.id, values)
        } catch { errorBanner = error.localizedDescription }
    }

    private func acknowledge(_ message: MessageDto) {
        guard let key = message.clientMessageId, message.sender.id == settings.cachedUser?.id else { return }
        if let item = pending.first(where: { $0.id == key && $0.room == message.conversationId }) {
            dismissPending(item)
        }
    }

    func sendPending(_ item: PendingMessage) async {
        if let index = pending.firstIndex(where: { $0.id == item.id }) {
            guard pending[index].error != nil else { return }
            pending[index].error = nil
        } else {
            pending.append(item)
        }
        flushComposers()
        do {
            let sent = try await apiClient.sendMessage(conversationId: item.room, payload: item.request)
            guard pending.contains(where: { $0.id == item.id }) else { return }
            dismissPending(item)
            appendMessageAndPromoteConversation(sent)
        } catch {
            if let index = pending.firstIndex(where: { $0.id == item.id }) {
                pending[index].error = error.localizedDescription
            }
        }
    }

    func sendTextMessage(conversationId: Int64, text: String, replyToId: Int64?) async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        let extractedLink = MarkdownMessageFormatter.extractFirstLink(from: trimmed)
        let payload = SendMessageRequest(
            content: trimmed,
            attachmentUrl: extractedLink?.url.absoluteString,
            attachmentType: extractedLink != nil ? "LINK" : nil,
            attachmentName: extractedLink?.label,
            attachmentSize: nil,
            replyToId: replyToId
        )
        await sendPending(PendingMessage(room: conversationId, request: payload))
    }

    func beginUpload(_ room: Int64) -> UUID? {
        guard uploads[room] == nil, conversation(for: room)?.isUnfriendedPrivate == false else { return nil }
        let id = UUID()
        uploads[room] = (id, drafts.removeValue(forKey: room) ?? ChatDraft())
        flushComposers()
        return id
    }

    func cancelUpload(_ room: Int64, id: UUID) {
        guard let upload = uploads[room], upload.id == id else { return }
        uploads.removeValue(forKey: room)
        if drafts[room] == nil && upload.draft != ChatDraft() { drafts[room] = upload.draft }
        flushComposers()
    }

    func uploadAndSendAttachment(
        conversationId: Int64, uploadID: UUID, data: Data, fileName: String, mimeType: String
    ) async throws {
        guard let upload = uploads[conversationId], upload.id == uploadID else { return }
        let uploaded = try await apiClient.uploadFile(data: data, fileName: fileName, mimeType: mimeType)
        guard uploads[conversationId]?.id == uploadID,
              conversation(for: conversationId)?.isUnfriendedPrivate == false else { return }
        uploads.removeValue(forKey: conversationId)
        let caption = upload.draft.text
        let replyToId = upload.draft.replyToId
        let prefix: String
        switch uploaded.kind.uppercased() {
        case "IMAGE":
            prefix = "[Hình ảnh]"
        case "VIDEO":
            prefix = "[Video]"
        default:
            prefix = "[Tệp]"
        }

        let cleanCaption = caption.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalContent = cleanCaption.isEmpty ? "\(prefix) \(uploaded.fileName)" : cleanCaption

        let payload = SendMessageRequest(
            content: finalContent,
            attachmentUrl: uploaded.url,
            attachmentType: uploaded.kind,
            attachmentName: uploaded.fileName,
            attachmentSize: uploaded.fileSize,
            replyToId: replyToId
        )
        await sendPending(PendingMessage(room: conversationId, request: payload))
    }

    // MARK: - Friends & Requests

    func loadFriends() async {
        isLoadingFriends = true
        defer { isLoadingFriends = false }
        if let list = try? await apiClient.getFriends() {
            friends = list
        }
    }

    func loadFriendRequests() async {
        isLoadingRequests = true
        defer { isLoadingRequests = false }

        async let receivedTask = apiClient.getReceivedFriendRequests()
        async let sentTask = apiClient.getSentFriendRequests()

        let received = try? await receivedTask
        let sent = try? await sentTask
        if let received {
            receivedRequests = received.filter { $0.status.uppercased() == "PENDING" }
        }
        if let sent {
            sentRequests = sent.filter { $0.status.uppercased() == "PENDING" }
        }
    }

    func searchUsers(keyword: String) async throws -> [UserSearchResponse] {
        let clean = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "^@+", with: "", options: .regularExpression)
        guard !clean.isEmpty else { return [] }
        let results = try await apiClient.searchUsers(keyword: clean)
            .filter { $0.username.lowercased() != currentUsername.lowercased() }

        let clearedUserIds = Set(
            results
                .filter { $0.isFriend != true && ($0.friendshipStatus ?? "").uppercased() != "PENDING" }
                .map(\.id)
        )
        if !clearedUserIds.isEmpty {
            sentRequests.removeAll { clearedUserIds.contains($0.addresseeId) }
            receivedRequests.removeAll { clearedUserIds.contains($0.requesterId) }
        }
        return results
    }

    func friendshipRelation(for user: UserSearchResponse) -> UserFriendshipRelation {
        if user.isFriend == true || user.friendshipStatus?.uppercased() == "ACCEPTED" {
            return .friend
        }
        if friends.contains(where: { $0.id == user.id || $0.username.lowercased() == user.username.lowercased() }) {
            return .friend
        }
        if let incoming = receivedRequests.first(where: { $0.requesterId == user.id }) {
            return .receivedPending(friendshipId: incoming.id)
        }
        if user.friendshipStatus?.uppercased() == "PENDING" ||
            sentRequests.contains(where: { $0.addresseeId == user.id }) {
            return .sentPending
        }
        return .none
    }

    func sendFriendRequest(to userId: Int64) async throws {
        let created = try await apiClient.sendFriendRequest(targetUserId: userId)
        if !sentRequests.contains(where: { $0.id == created.id }) {
            sentRequests.insert(created, at: 0)
        }
        for idx in conversations.indices {
            if !conversations[idx].isGroup && conversations[idx].targetUserId == userId {
                conversations[idx].friendshipStatus = "PENDING"
            }
        }
    }

    func unfriend(userId: Int64) async throws {
        _ = try await apiClient.unfriend(targetUserId: userId)
        friends.removeAll { $0.id == userId }
        receivedRequests.removeAll { $0.requesterId == userId }
        sentRequests.removeAll { $0.addresseeId == userId }
        for idx in conversations.indices {
            if !conversations[idx].isGroup && conversations[idx].targetUserId == userId {
                conversations[idx].isFriend = false
                conversations[idx].friendshipStatus = nil
            }
        }
    }

    func acceptFriendRequest(_ friendshipId: Int64) async throws {
        _ = try await apiClient.acceptFriendRequest(friendshipId: friendshipId)
        receivedRequests.removeAll { $0.id == friendshipId }
        await loadFriends()
        await loadConversations()
    }

    func rejectFriendRequest(_ friendshipId: Int64) async throws {
        _ = try await apiClient.rejectFriendRequest(friendshipId: friendshipId)
        receivedRequests.removeAll { $0.id == friendshipId }
    }

    func cancelSentFriendRequest(_ friendshipId: Int64) async throws {
        let targetUserId = sentRequests.first(where: { $0.id == friendshipId })?.addresseeId
        _ = try await apiClient.cancelSentFriendRequest(friendshipId: friendshipId)
        sentRequests.removeAll { $0.id == friendshipId }
        if let targetUserId {
            for idx in conversations.indices {
                if !conversations[idx].isGroup && conversations[idx].targetUserId == targetUserId {
                    conversations[idx].friendshipStatus = nil
                }
            }
        }
    }

    // MARK: - Realtime Event Handling

    private func wireRealtimeCallbacks() {
        stompClient.onConnectionStateChanged = { [weak self] connected in
            self?.isRealtimeConnected = connected
            if connected {
                Task {
                    guard let self else { return }
                    await self.loadConversations()
                    if let id = self.activeConversationId, !self.loadingMessagesConversationIds.contains(id) {
                        await self.loadInitialMessages(conversationId: id)
                    }
                }
            }
        }

        stompClient.onMessageReceived = { [weak self] dto in
            self?.handleIncomingRealtimeMessage(dto)
        }

        stompClient.onMessageDeletionReceived = { [weak self] ev in
            self?.handleIncomingMessageDeletion(ev)
        }

        stompClient.onFriendshipReceived = { [weak self] event in
            guard let self else { return }
            Task {
                await self.handleFriendshipOrGroupRealtimeEvent(event)
            }
        }

        stompClient.onPresenceReceived = { [weak self] event in
            self?.handleIncomingPresence(event)
        }
    }

    private func handleFriendshipOrGroupRealtimeEvent(_ event: FriendshipEventDto) async {
        let eventType = (event.type ?? "").uppercased()
        if eventType == "CONVERSATION_DELETED", let id = event.targetUserId {
            removeConversation(id)
            return
        }
        if eventType == "PEER_READ", let id = event.conversationId, let through = event.messageId {
            seenThrough[id] = max(seenThrough[id] ?? 0, through)
            return
        }
        if eventType == "MESSAGE_REACTIONS", let room = event.conversationId, let id = event.messageId {
            updateReactions(room, id, event.reactions ?? [:])
            return
        }
        if eventType == "CONVERSATION_READ" {
            if let id = event.targetUserId, let through = event.messageId,
               messagesByConversation[id]?.last?.id == through {
                unreadCountByConversation[id] = 0
            } else {
                await loadConversations()
            }
            return
        }
        let isGroupEvent = eventType.hasPrefix("GROUP_")

        if isGroupEvent {
            await loadConversations()

            var affectedIds: Set<Int64> = []
            if let cid = event.conversationId {
                affectedIds.insert(cid)
            }
            if let activeId = activeConversationId {
                affectedIds.insert(activeId)
            }
            affectedIds.formUnion(groupMembersByConversation.keys)
            affectedIds.formUnion(groupJoinRequestsByConversation.keys)

            for cid in affectedIds {
                guard let conv = conversation(for: cid), conv.isGroup else { continue }
                await loadConversationMembers(conversationId: cid)
                if conv.canCurrentUserManageGroupRequests {
                    await loadGroupJoinRequests(conversationId: cid)
                } else {
                    groupJoinRequestsByConversation.removeValue(forKey: cid)
                }
            }
        } else {
            async let f: Void = loadFriends()
            async let r: Void = loadFriendRequests()
            async let c: Void = loadConversations()
            _ = await (f, r, c)
        }
    }

    func markRead(_ message: MessageDto) {
        let id = message.conversationId
        guard activeConversationId == id, messagesByConversation[id]?.last?.id == message.id,
              (unreadCountByConversation[id] ?? 0) > 0 else { return }
        Task {
            do {
                try await apiClient.markRead(id, through: message.id)
                if messagesByConversation[id]?.last?.id == message.id { unreadCountByConversation[id] = 0 }
            } catch {
                errorBanner = error.localizedDescription
            }
        }
    }

    private func handleIncomingRealtimeMessage(_ dto: MessageDto) {
        acknowledge(dto)
        guard messagesByConversation[dto.conversationId]?.contains(where: { $0.id == dto.id }) != true else { return }
        let existedConversation = conversations.contains(where: { $0.id == dto.conversationId })
        appendMessageAndPromoteConversation(dto)

        let isFromMe = dto.sender.username.lowercased() == currentUsername.lowercased()
        if !isFromMe {
            unreadCountByConversation[dto.conversationId, default: 0] += 1
        }

        if !existedConversation {
            Task {
                await loadConversations()
            }
        }
    }

    private func appendMessageAndPromoteConversation(_ dto: MessageDto) {
        var messages = messagesByConversation[dto.conversationId] ?? []
        if !messages.contains(where: { $0.id == dto.id }) {
            messages.append(dto)
            messagesByConversation[dto.conversationId] = messages.sorted { $0.id < $1.id }
        }

        if let index = conversations.firstIndex(where: { $0.id == dto.conversationId }) {
            var updated = conversations.remove(at: index)
            updated.lastMessage = dto.content
            updated.lastMessageSenderName = dto.sender.displayName
            updated.lastMessageSenderUsername = dto.sender.username
            updated.lastMessageTime = dto.createdAt
            conversations.insert(updated, at: 0)
        }
    }

    private func handleIncomingMessageDeletion(_ ev: DeleteMessagesResponse) {
        Task { await loadConversations() }
        let idSet = Set(ev.deletedIds)
        if var draft = drafts[ev.conversationId], let parent = draft.replyToId, idSet.contains(parent) {
            draft.replyToId = nil
            setDraft(ev.conversationId, draft)
        }
        if var list = messagesByConversation[ev.conversationId] {
            list.removeAll { idSet.contains($0.id) }
            messagesByConversation[ev.conversationId] = list
        }
        if let index = conversations.firstIndex(where: { $0.id == ev.conversationId }) {
            conversations[index].lastMessage = ev.lastMessage
            conversations[index].lastMessageSenderName = ev.lastMessageSenderName
            conversations[index].lastMessageSenderUsername = ev.lastMessageSenderUsername
            if let lastTime = ev.lastMessageTime {
                conversations[index].lastMessageTime = lastTime
            }
        }
    }

    private func handleIncomingPresence(_ event: PresenceEvent) {
        let onlineFlag = event.isOnline ?? false
        let resolvedStatus = event.presenceStatus ?? (onlineFlag ? "ONLINE" : "OFFLINE")

        if event.username.lowercased() == currentUsername.lowercased() {
            if onlineFlag {
                settings.presenceMode = UserPresenceMode.fromServer(resolvedStatus)
            }
        }

        for index in conversations.indices {
            guard !conversations[index].isGroup else { continue }
            let matchesId = conversations[index].targetUserId == event.userId
            let matchesUsername = conversations[index].targetUsername?.lowercased() == event.username.lowercased()
            if matchesId || matchesUsername {
                conversations[index].isOnline = onlineFlag
                conversations[index].presenceStatus = resolvedStatus
                if let lastSeen = event.lastSeen {
                    conversations[index].lastSeen = lastSeen
                }
            }
        }

        for index in friends.indices {
            if friends[index].id == event.userId ||
                friends[index].username.lowercased() == event.username.lowercased() {
                friends[index].isOnline = onlineFlag
                friends[index].presenceStatus = resolvedStatus
                if let lastSeen = event.lastSeen {
                    friends[index].lastSeen = lastSeen
                }
            }
        }

        for (convId, var members) in groupMembersByConversation {
            var updatedAny = false
            for idx in members.indices {
                if members[idx].id == event.userId {
                    members[idx].isOnline = onlineFlag
                    members[idx].presenceStatus = resolvedStatus
                    if let lastSeen = event.lastSeen {
                        members[idx].lastSeen = lastSeen
                    }
                    updatedAny = true
                }
            }
            if updatedAny {
                groupMembersByConversation[convId] = members
            }
        }
    }
}
