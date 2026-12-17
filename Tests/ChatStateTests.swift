import Foundation

@main
struct ChatStateTests {
    static func main() throws {
        let decoder = JSONDecoder()
        let session = try decoder.decode(AuthResponse.self,
            from: Data(#"{"id":1,"username":"me","token":"fixture"}"#.utf8))
        let subscriptions = StompFrame.topics(for: session.username)
        precondition(subscriptions.count == 4 && subscriptions.contains("/topic/users/me"))
        precondition(StompFrame.topics(for: "other").allSatisfy { !$0.hasSuffix("/me") })
        let request = SendMessageRequest(content: "test", replyToId: 12)
        let retry = try decoder.decode(SendMessageRequest.self, from: JSONEncoder().encode(request))
        precondition(retry.clientMessageId == request.clientMessageId && retry.replyToId == 12)
        let cache = ComposerCache(drafts: [7: ChatDraft(text: "next"), 8: ChatDraft(text: "other", replyToId: 3)],
                                  pending: [PendingMessage(room: 7, request: request)])
        let restored = try decoder.decode(ComposerCache.self, from: JSONEncoder().encode(cache)).restored()
        precondition(restored.drafts == cache.drafts)
        precondition(restored.pending.first?.request == request && restored.pending.first?.error != nil)
        let reaction = try decoder.decode(FriendshipEventDto.self, from: Data(
            #"{"type":"MESSAGE_REACTIONS","conversationId":7,"messageId":12,"reactions":{"3":"🔥"}}"#.utf8))
        precondition(reaction.reactions?["3"] == "🔥")
        let sender = SenderDto(id: 1, username: "me", fullName: nil, avatarUrl: nil)
        func message(_ id: Int64) -> MessageDto {
            MessageDto(id: id, conversationId: 7, sender: sender, content: "hello", attachmentUrl: nil,
                       attachmentType: nil, attachmentName: nil, attachmentSize: nil, createdAt: nil)
        }
        let page = MessageHistoryResponse(conversationId: 7, conversationType: "PRIVATE", messages: [message(2)],
                                          size: 1, hasMore: false, oldestMessageId: 2)
        let merged = page.withRealtime([message(1), message(2), message(3)], initialIDs: [1])
        precondition(merged.map(\.id) == [2, 3])
        let room = try decoder.decode(ConversationItemResponse.self,
                                      from: Data(#"{"id":7,"type":"PRIVATE","unreadCount":2}"#.utf8))
        precondition(room.unreadCount == 2)
        let event = try decoder.decode(DeleteMessagesResponse.self,
                                        from: Data(#"{"conversationId":7,"deletedIds":[41],"mode":"FOR_ME"}"#.utf8))
        precondition(event.deletedIds == [41])
        let file = try decoder.decode(UploadResponse.self, from: Data(
            #"{"url":"/uploads/a","fileName":"a","fileSize":"1 KB","contentType":"text/plain","kind":"FILE"}"#.utf8))
        precondition(file.url == "/uploads/a" && file.kind == "FILE")
        let frame = StompFrame(command: "MESSAGE", headers: ["destination": "/topic/users/me"], body: "hello")
        let wire = frame.serialize()
        let partial = StompFrame.parseFrames(from: String(wire.dropLast()))
        precondition(partial.frames.isEmpty)
        let complete = StompFrame.parseFrames(from: partial.remainder + "\u{0000}")
        precondition(complete.frames.first?.body == "hello" && complete.remainder.isEmpty)
    }
}
