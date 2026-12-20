//
//  UITestChatRepository.swift
//  Marauders
//

import Foundation

/// In-memory chat for UI tests — no network. Two conversations exist at launch: `@friend`, whose last message is
/// unread, and `@olena`, which is read. Any other handle is an empty conversation, and a send to it starts one. Every
/// conversation can be written to. An answer is the whole conversation in one page (`before`, `after` and `limit` are
/// ignored), and reading it through a message marks the whole conversation read. With `failsOnce` the first send, text or
/// voice, fails with a 503, so a UI test can see a message that was not sent and retry it. A voice message that is sent
/// is listed like a text message, and the audio of any voice message is the same silent m4a (`UITestVoiceAudio`), which
/// the real player opens.
///
/// With `seedsVoiceMessages` (`UITEST_CHAT_VOICE_SEED`) `@friend` has two more messages, newer than the others: a voice
/// message in Thai (declared `th`, 12 s, with its text) and an audio-only one (no text, 5 s).
final class UITestChatRepository: ChatRepository, ChatVoiceRepository, @unchecked Sendable {
    private struct Conversation {
        let handle: String
        /// Newest first.
        var messages: [ChatMessage]
        var isUnread: Bool
    }

    private var conversations: [String: Conversation]
    private var failsNextSend: Bool

    init(failsOnce: Bool = false, seedsVoiceMessages: Bool = false) {
        failsNextSend = failsOnce
        let now = Date()
        var friendMessages = [
            ChatMessage(body: "ดีใจที่ได้คุยกัน", createdAt: now.addingTimeInterval(-300)),
            ChatMessage(
                body: "Hi! I'm good, thanks.", createdAt: now.addingTimeInterval(-480), fromViewer: true,
                clientID: UUID()),
            ChatMessage(body: "สวัสดีครับ วันนี้เป็นอย่างไรบ้าง", createdAt: now.addingTimeInterval(-600)),
        ]
        if seedsVoiceMessages {
            // Newest first. The text of the Thai one has a fixed English translation in `UITestChatTranslationEngine`.
            friendMessages.insert(
                contentsOf: [
                    ChatMessage(body: "", createdAt: now.addingTimeInterval(-120), voice: ChatVoice(durationMs: 5_000)),
                    ChatMessage(
                        body: "ขอบคุณที่ติดตามนะครับ ไว้เจอกัน", language: "th", createdAt: now.addingTimeInterval(-240),
                        voice: ChatVoice(durationMs: 12_000)),
                ], at: 0)
        }
        conversations = [
            "@friend": Conversation(handle: "@friend", messages: friendMessages, isUnread: true),
            "@olena": Conversation(
                handle: "@olena",
                messages: [ChatMessage(body: "Привіт! Дякую за підписку.", createdAt: now.addingTimeInterval(-3_600))],
                isUnread: false
            ),
        ]
    }

    /// What the container hands it: the launch arguments, `UITEST_CHAT_SEND_FAILS_ONCE` and `UITEST_CHAT_VOICE_SEED`.
    convenience init(arguments: [String]) {
        self.init(
            failsOnce: arguments.contains("UITEST_CHAT_SEND_FAILS_ONCE"),
            seedsVoiceMessages: arguments.contains("UITEST_CHAT_VOICE_SEED"))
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

    func sendMessage(handle: String, body: String, language: String?, clientID: UUID) async throws -> ChatMessage {
        try failTheFirstSendIfAsked()
        let message = ChatMessage(body: body, language: language, fromViewer: true, clientID: clientID)
        append(message, toConversationWith: handle)
        return message
    }

    func markRead(handle: String, throughMessageID: UUID) async throws {
        conversations[UserHandle.normalized(handle)]?.isUnread = false
    }

    func sendVoiceMessage(handle: String, draft: ChatVoiceDraft, clientID: UUID) async throws -> ChatMessage {
        try failTheFirstSendIfAsked()
        let message = ChatMessage(
            body: draft.transcript, fromViewer: true, clientID: clientID,
            voice: ChatVoice(durationMs: draft.recording.durationMs))
        append(message, toConversationWith: handle)
        return message
    }

    func downloadVoiceAudio(handle: String, messageID: UUID) async throws -> Data {
        UITestVoiceAudio.data
    }

    /// The one send that `failsOnce` fails, whichever kind of message it is.
    private func failTheFirstSendIfAsked() throws {
        guard failsNextSend else { return }
        failsNextSend = false
        throw ChatError.serverError(503)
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
