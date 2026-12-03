//
//  UITestChatRepository.swift
//  Marauders
//

import Foundation

/// In-memory chat for UI tests — no network. Two conversations exist at launch: `@friend`, whose last message is
/// unread, and `@olena`, which is read. Any other handle is an empty conversation, and a send to it starts one. Every
/// conversation can be written to. An answer is the whole conversation in one page (`before`, `after` and `limit` are
/// ignored), and reading it through a message marks the whole conversation read. With `failsOnce` the first send fails
/// with a 503, so a UI test can see a message that was not sent and retry it. A voice message that is sent is listed like
/// a text message, and the audio of any voice message is the same few bytes.
final class UITestChatRepository: ChatRepository, ChatVoiceRepository, @unchecked Sendable {
    private struct Conversation {
        let handle: String
        /// Newest first.
        var messages: [ChatMessage]
        var isUnread: Bool
    }

    /// The start of an m4a file: the `ftyp` box that begins an MP4 container (its size of 24 bytes, its name, the major
    /// brand, a version and two compatible brands). It looks like an m4a and holds no audio, so it cannot be played.
    private static let voiceAudio = Data(
        [0, 0, 0, 24] + Array("ftypM4A ".utf8) + [0, 0, 0, 0] + Array("M4A mp42".utf8) as [UInt8])

    private var conversations: [String: Conversation]
    private var failsNextSend: Bool

    init(failsOnce: Bool = false) {
        failsNextSend = failsOnce
        let now = Date()
        conversations = [
            "@friend": Conversation(
                handle: "@friend",
                messages: [
                    ChatMessage(body: "ดีใจที่ได้คุยกัน", createdAt: now.addingTimeInterval(-300)),
                    ChatMessage(
                        body: "Hi! I'm good, thanks.", createdAt: now.addingTimeInterval(-480), fromViewer: true,
                        clientID: UUID()),
                    ChatMessage(body: "สวัสดีครับ วันนี้เป็นอย่างไรบ้าง", createdAt: now.addingTimeInterval(-600)),
                ],
                isUnread: true
            ),
            "@olena": Conversation(
                handle: "@olena",
                messages: [ChatMessage(body: "Привіт! Дякую за підписку.", createdAt: now.addingTimeInterval(-3_600))],
                isUnread: false
            ),
        ]
    }

    func fetchInbox() async throws -> ChatInbox {
        let items = conversations.values
            .compactMap { conversation -> ChatConversation? in
                guard let last = conversation.messages.first else { return nil }
                return ChatConversation(
                    handle: conversation.handle, avatarURL: nil, lastMessage: last, isUnread: conversation.isUnread)
            }
            .sorted { $0.lastMessage.createdAt > $1.lastMessage.createdAt }
        return ChatInbox(items: items, unreadCount: items.filter(\.isUnread).count)
    }

    func fetchUnreadCount() async throws -> Int {
        conversations.values.filter(\.isUnread).count
    }

    func fetchMessages(handle: String, before: UUID?, after: UUID?, limit: Int) async throws -> ChatMessagePage {
        let messages = conversations[UserHandle.normalized(handle)]?.messages ?? []
        return ChatMessagePage(items: messages, hasMore: false, canSend: true)
    }

    func sendMessage(handle: String, body: String, clientID: UUID) async throws -> ChatMessage {
        if failsNextSend {
            failsNextSend = false
            throw ChatError.serverError(503)
        }
        let message = ChatMessage(body: body, fromViewer: true, clientID: clientID)
        append(message, toConversationWith: handle)
        return message
    }

    func markRead(handle: String, throughMessageID: UUID) async throws {
        conversations[UserHandle.normalized(handle)]?.isUnread = false
    }

    func sendVoiceMessage(handle: String, draft: ChatVoiceDraft, clientID: UUID) async throws -> ChatMessage {
        let message = ChatMessage(
            body: draft.transcript, fromViewer: true, clientID: clientID,
            voice: ChatVoice(durationMs: draft.recording.durationMs))
        append(message, toConversationWith: handle)
        return message
    }

    func downloadVoiceAudio(handle: String, messageID: UUID) async throws -> Data {
        Self.voiceAudio
    }

    private func append(_ message: ChatMessage, toConversationWith handle: String) {
        let key = UserHandle.normalized(handle)
        var conversation = conversations[key] ?? Conversation(handle: key, messages: [], isUnread: false)
        conversation.messages.insert(message, at: 0)
        // The last message is the viewer's own now, which nobody has to read.
        conversation.isUnread = false
        conversations[key] = conversation
    }
}
