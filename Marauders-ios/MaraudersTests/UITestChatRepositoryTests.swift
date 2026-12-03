//
//  UITestChatRepositoryTests.swift
//  Marauders
//

import Foundation
import Testing

@testable import Marauders

@MainActor
struct UITestChatRepositoryTests {
    private static let clientID = UUID(uuidString: "11111111-2222-4333-8444-555555555555")!

    // MARK: - What is there at launch

    @Test func theSeededInboxHasFriendUnreadAndOlenaRead() async throws {
        let repository = UITestChatRepository()

        let inbox = try await repository.fetchInbox()

        // Newest first: the friend wrote five minutes ago, Olena an hour ago.
        #expect(inbox.items.map(\.handle) == ["@friend", "@olena"])
        #expect(inbox.items.map(\.isUnread) == [true, false])
        #expect(inbox.unreadCount == 1)
        #expect(try await repository.fetchUnreadCount() == 1)

        let friend = try #require(inbox.items.first)
        #expect(friend.lastMessage.body == "ดีใจที่ได้คุยกัน")
        #expect(friend.lastMessage.fromViewer == false)
        #expect(friend.avatarURL == nil)

        let olena = try #require(inbox.items.last)
        #expect(olena.lastMessage.body == "Привіт! Дякую за підписку.")
        #expect(olena.lastMessage.fromViewer == false)
    }

    @Test func theFriendConversationHoldsThreeMessagesNewestFirst() async throws {
        let repository = UITestChatRepository()

        let page = try await repository.fetchMessages(handle: "@friend", before: nil, after: nil, limit: 30)

        let newestFirst = ["ดีใจที่ได้คุยกัน", "Hi! I'm good, thanks.", "สวัสดีครับ วันนี้เป็นอย่างไรบ้าง"]
        #expect(page.items.map(\.body) == newestFirst)
        #expect(page.items.map(\.fromViewer) == [false, true, false])
        #expect(page.hasMore == false)
        #expect(page.canSend == true)

        // Ten minutes ago, eight minutes ago, and the last one after those.
        let now = Date()
        let ages = page.items.map { now.timeIntervalSince($0.createdAt) }
        #expect(ages.sorted() == ages)
        #expect(abs(ages[2] - 600) < 5)
        #expect(abs(ages[1] - 480) < 5)
    }

    @Test func olenaWroteOneUkrainianMessage() async throws {
        let repository = UITestChatRepository()

        let page = try await repository.fetchMessages(handle: "@olena", before: nil, after: nil, limit: 30)

        #expect(page.items.map(\.body) == ["Привіт! Дякую за підписку."])
        #expect(page.items.map(\.fromViewer) == [false])
        #expect(page.canSend == true)
    }

    @Test func anyOtherHandleIsAnEmptyConversationThatCanBeWrittenTo() async throws {
        let repository = UITestChatRepository()

        let page = try await repository.fetchMessages(handle: "@stranger", before: nil, after: nil, limit: 30)

        #expect(page == ChatMessagePage(items: [], hasMore: false, canSend: true))
        // Looking at it does not make it a conversation of the inbox.
        #expect(try await repository.fetchInbox().items.map(\.handle) == ["@friend", "@olena"])
    }

    @Test func handlesAreComparedTheWayTheAppKeysThem() async throws {
        let repository = UITestChatRepository()

        let page = try await repository.fetchMessages(handle: "Friend", before: nil, after: nil, limit: 30)

        #expect(page.items.count == 3)
    }

    // MARK: - Reading

    @Test func markReadClearsTheUnreadMark() async throws {
        let repository = UITestChatRepository()
        let page = try await repository.fetchMessages(handle: "@friend", before: nil, after: nil, limit: 30)
        let newest = try #require(page.items.first)

        try await repository.markRead(handle: "@friend", throughMessageID: newest.id)

        let inbox = try await repository.fetchInbox()
        #expect(inbox.items.map(\.isUnread) == [false, false])
        #expect(inbox.unreadCount == 0)
        #expect(try await repository.fetchUnreadCount() == 0)
    }

    @Test func markingAConversationThatIsNotThereChangesNothing() async throws {
        let repository = UITestChatRepository()

        try await repository.markRead(handle: "@stranger", throughMessageID: UUID())

        #expect(try await repository.fetchUnreadCount() == 1)
    }

    // MARK: - Sending

    @Test func aSendIsReturnedAndListed() async throws {
        let repository = UITestChatRepository()

        let sent = try await repository.sendMessage(handle: "@friend", body: "See you soon", clientID: Self.clientID)

        #expect(sent.body == "See you soon")
        #expect(sent.fromViewer == true)
        #expect(sent.clientID == Self.clientID)
        #expect(abs(Date().timeIntervalSince(sent.createdAt)) < 5)

        let page = try await repository.fetchMessages(handle: "@friend", before: nil, after: nil, limit: 30)
        #expect(page.items.count == 4)
        #expect(page.items.first == sent)

        // The last message is now the viewer's own, so the conversation is no longer unread, and it leads the inbox.
        let inbox = try await repository.fetchInbox()
        #expect(inbox.items.first?.handle == "@friend")
        #expect(inbox.items.first?.lastMessage == sent)
        #expect(inbox.items.first?.isUnread == false)
        #expect(inbox.unreadCount == 0)
    }

    @Test func aSendToAnotherHandleStartsAConversationThatTheInboxLists() async throws {
        let repository = UITestChatRepository()

        let sent = try await repository.sendMessage(handle: "Stranger", body: "Hello", clientID: Self.clientID)

        let page = try await repository.fetchMessages(handle: "@stranger", before: nil, after: nil, limit: 30)
        #expect(page.items == [sent])
        let inbox = try await repository.fetchInbox()
        #expect(inbox.items.map(\.handle) == ["@stranger", "@friend", "@olena"])
        #expect(inbox.items.first?.isUnread == false)
    }

    @Test func failsOnceFailsOnlyTheFirstSend() async throws {
        let repository = UITestChatRepository(failsOnce: true)

        await #expect(throws: ChatError.serverError(503)) {
            _ = try await repository.sendMessage(handle: "@friend", body: "First", clientID: Self.clientID)
        }
        // The failed send stored nothing.
        let before = try await repository.fetchMessages(handle: "@friend", before: nil, after: nil, limit: 30)
        #expect(before.items.count == 3)

        let retried = try await repository.sendMessage(handle: "@friend", body: "First", clientID: Self.clientID)
        let second = try await repository.sendMessage(handle: "@friend", body: "Second", clientID: UUID())

        #expect(retried.clientID == Self.clientID)
        #expect(second.body == "Second")
        let after = try await repository.fetchMessages(handle: "@friend", before: nil, after: nil, limit: 30)
        #expect(Array(after.items.map(\.body).prefix(2)) == ["Second", "First"])
    }

    @Test func withoutFailsOnceEverySendSucceeds() async throws {
        let repository = UITestChatRepository()

        _ = try await repository.sendMessage(handle: "@friend", body: "One", clientID: UUID())
        _ = try await repository.sendMessage(handle: "@friend", body: "Two", clientID: UUID())

        let page = try await repository.fetchMessages(handle: "@friend", before: nil, after: nil, limit: 30)
        #expect(page.items.count == 5)
    }

    // MARK: - Voice messages

    @Test func aVoiceMessageIsSentAsTheViewersOwnWithItsTextAndLengthAndListed() async throws {
        let repository = UITestChatRepository()
        let recording = ChatVoiceRecording(fileURL: URL(fileURLWithPath: "/chat-voice/take-1.m4a"), durationMs: 12_000)
        let draft = ChatVoiceDraft(recording: recording, transcript: "สวัสดี", language: "th")

        let sent = try await repository.sendVoiceMessage(handle: "@friend", draft: draft, clientID: Self.clientID)

        #expect(sent.body == "สวัสดี")
        #expect(sent.voice == ChatVoice(durationMs: 12_000))
        #expect(sent.fromViewer == true)
        #expect(sent.clientID == Self.clientID)

        let page = try await repository.fetchMessages(handle: "@friend", before: nil, after: nil, limit: 30)
        #expect(page.items.count == 4)
        #expect(page.items.first == sent)
        // As after a text send, the last message is the viewer's own and leads the inbox.
        let inbox = try await repository.fetchInbox()
        #expect(inbox.items.first?.lastMessage == sent)
        #expect(inbox.items.first?.isUnread == false)
    }

    @Test func theAudioOfAVoiceMessageStartsLikeAnM4A() async throws {
        let repository = UITestChatRepository()

        let audio = try await repository.downloadVoiceAudio(handle: "@friend", messageID: UUID())

        // An MP4 container starts with a box named `ftyp`, after the four bytes of its size.
        #expect(String(decoding: audio.dropFirst(4).prefix(4), as: UTF8.self) == "ftyp")
    }
}
