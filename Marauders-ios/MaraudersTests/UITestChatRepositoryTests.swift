//
//  UITestChatRepositoryTests.swift
//  Marauders
//

import AVFoundation
import Foundation
import Testing

@testable import Marauders

@MainActor
struct UITestChatRepositoryTests {
    private static let clientID = UUID(uuidString: "11111111-2222-4333-8444-555555555555")!

    /// A recording of the viewer's, as the card hands it over.
    private static let draft = ChatVoiceDraft(
        recording: ChatVoiceRecording(fileURL: URL(fileURLWithPath: "/chat-voice/take-1.m4a"), durationMs: 12_000),
        transcript: "สวัสดี", language: "th")

    private func friendMessages(_ repository: UITestChatRepository) async throws -> [ChatMessage] {
        try await repository.fetchMessages(handle: "@friend", before: nil, after: nil, limit: 30).items
    }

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

        let sent = try await repository.sendMessage(
            handle: "@friend", body: "See you soon", language: nil, clientID: Self.clientID)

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

    /// The Worker answers the message it stored, language included.
    @Test func aSendKeepsTheLanguageItIsSentWith() async throws {
        let repository = UITestChatRepository()

        let sent = try await repository.sendMessage(
            handle: "@friend", body: "Hi", language: "en", clientID: Self.clientID)

        #expect(sent.language == "en")
    }

    @Test func aSendToAnotherHandleStartsAConversationThatTheInboxLists() async throws {
        let repository = UITestChatRepository()

        let sent = try await repository.sendMessage(
            handle: "Stranger", body: "Hello", language: nil, clientID: Self.clientID)

        let page = try await repository.fetchMessages(handle: "@stranger", before: nil, after: nil, limit: 30)
        #expect(page.items == [sent])
        let inbox = try await repository.fetchInbox()
        #expect(inbox.items.map(\.handle) == ["@stranger", "@friend", "@olena"])
        #expect(inbox.items.first?.isUnread == false)
    }

    @Test func failsOnceFailsOnlyTheFirstSend() async throws {
        let repository = UITestChatRepository(failsOnce: true)

        await #expect(throws: ChatError.serverError(503)) {
            _ = try await repository.sendMessage(
                handle: "@friend", body: "First", language: nil, clientID: Self.clientID)
        }
        // The failed send stored nothing.
        let before = try await repository.fetchMessages(handle: "@friend", before: nil, after: nil, limit: 30)
        #expect(before.items.count == 3)

        let retried = try await repository.sendMessage(
            handle: "@friend", body: "First", language: nil, clientID: Self.clientID)
        let second = try await repository.sendMessage(
            handle: "@friend", body: "Second", language: nil, clientID: UUID())

        #expect(retried.clientID == Self.clientID)
        #expect(second.body == "Second")
        let after = try await repository.fetchMessages(handle: "@friend", before: nil, after: nil, limit: 30)
        #expect(Array(after.items.map(\.body).prefix(2)) == ["Second", "First"])
    }

    @Test func withoutFailsOnceEverySendSucceeds() async throws {
        let repository = UITestChatRepository()

        _ = try await repository.sendMessage(handle: "@friend", body: "One", language: nil, clientID: UUID())
        _ = try await repository.sendMessage(handle: "@friend", body: "Two", language: nil, clientID: UUID())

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

    /// A UI test plays the seeded messages through the real player, so the bytes must be audio that the system opens.
    @Test func theAudioOfAVoiceMessageIsTheSameDecodableAudioForEveryMessage() async throws {
        let repository = UITestChatRepository()
        let first = try await repository.downloadVoiceAudio(handle: "@friend", messageID: UUID())
        let second = try await repository.downloadVoiceAudio(handle: "@olena", messageID: UUID())
        let file = FileManager.default.temporaryDirectory.appending(
            path: "UITestChatRepositoryTests-\(UUID().uuidString).m4a")
        defer { try? FileManager.default.removeItem(at: file) }
        try first.write(to: file)

        let opened = try AVAudioFile(forReading: file)

        #expect(first == second)
        #expect(first == UITestVoiceAudio.data)
        #expect(opened.length == 48_000)
    }

    // MARK: - The voice seed

    @Test func underTheVoiceSeedTheFriendHasSentAThaiVoiceMessageAndAnAudioOnlyOne() async throws {
        let repository = UITestChatRepository(seedsVoiceMessages: true)

        let messages = try await friendMessages(repository)

        // Newest first: the two voice messages came after the three text messages the friend conversation always has.
        #expect(messages.count == 5)
        let audioOnly = messages[0]
        let thai = messages[1]
        #expect(thai.body == "ขอบคุณที่ติดตามนะครับ ไว้เจอกัน")
        #expect(thai.language == "th")
        #expect(thai.voice == ChatVoice(durationMs: 12_000))
        #expect(thai.fromViewer == false)
        #expect(audioOnly.body == "")
        #expect(audioOnly.language == nil)
        #expect(audioOnly.voice == ChatVoice(durationMs: 5_000))
        #expect(audioOnly.fromViewer == false)
        #expect(thai.createdAt < audioOnly.createdAt)
        #expect(Set(messages.map(\.id)).count == 5)
        // The three text messages are the ones every launch has.
        #expect(
            messages.dropFirst(2).map(\.body)
                == ["ดีใจที่ได้คุยกัน", "Hi! I'm good, thanks.", "สวัสดีครับ วันนี้เป็นอย่างไรบ้าง"])
        #expect(messages.dropFirst(2).allSatisfy { $0.voice == nil })
        #expect(thai.createdAt > messages[2].createdAt)
    }

    @Test func underTheVoiceSeedTheFriendConversationIsStillUnreadAndTheOtherOneIsAsItWas() async throws {
        let repository = UITestChatRepository(seedsVoiceMessages: true)

        let inbox = try await repository.fetchInbox()

        #expect(inbox.items.map(\.handle) == ["@friend", "@olena"])
        #expect(inbox.items.first?.lastMessage.voice == ChatVoice(durationMs: 5_000))
        #expect(inbox.items.map(\.isUnread) == [true, false])
        #expect(inbox.unreadCount == 1)
        let olena = try await repository.fetchMessages(handle: "@olena", before: nil, after: nil, limit: 30)
        #expect(olena.items.map(\.body) == ["Привіт! Дякую за підписку."])
    }

    @Test func withoutTheVoiceSeedNoMessageIsAVoiceMessage() async throws {
        let repository = UITestChatRepository()

        let messages = try await friendMessages(repository)

        #expect(messages.count == 3)
        #expect(messages.allSatisfy { $0.voice == nil })
    }

    /// What the container hands the repository: the launch arguments, each changing one thing.
    @Test func theLaunchArgumentsChooseTheSeedAndTheFirstSendThatFails() async throws {
        for arguments in [["UITEST"], ["UITEST", "UITEST_CHAT_SEND_FAILS_ONCE"]] {
            let messages = try await friendMessages(UITestChatRepository(arguments: arguments))
            #expect(messages.count == 3, "\(arguments)")
        }
        let seeded = UITestChatRepository(arguments: ["UITEST", "UITEST_CHAT_VOICE_SEED"])
        #expect(try await friendMessages(seeded).count == 5)
        // The seed does not make the first send fail.
        _ = try await seeded.sendMessage(handle: "@friend", body: "Hello", language: nil, clientID: Self.clientID)

        let failing = UITestChatRepository(arguments: ["UITEST", "UITEST_CHAT_SEND_FAILS_ONCE"])
        await #expect(throws: ChatError.serverError(503)) {
            _ = try await failing.sendMessage(
                handle: "@friend", body: "Hello", language: nil, clientID: Self.clientID)
        }
        // And that one does not seed.
        #expect(try await friendMessages(failing).count == 3)
    }

    /// The translation of the seeded Thai voice message is fixed too, like the text messages' of the same conversation,
    /// so a UI test can tell what the viewer reads and what the Listen button speaks.
    @Test func theSeededThaiVoiceMessageHasAFixedEnglishTranslation() async throws {
        let repository = UITestChatRepository(seedsVoiceMessages: true)
        let messages = try await friendMessages(repository)
        let thai = try #require(messages.first { $0.voice?.durationMs == 12_000 })
        let item = ChatTranslationItem(id: thai.id, text: thai.body)

        let outcomes = try await UITestChatTranslationEngine().translate([item], from: nil, to: "en")

        #expect(
            outcomes == [
                ChatTranslationOutcome(id: thai.id, text: "Thanks for following! See you around.", sourceCode: "th")
            ])
    }

    // MARK: - Voice sends that fail

    @Test func theFirstSendThatFailsMayBeAVoiceSendAndFailsOnlyOnce() async throws {
        let repository = UITestChatRepository(failsOnce: true)

        await #expect(throws: ChatError.serverError(503)) {
            _ = try await repository.sendVoiceMessage(handle: "@friend", draft: Self.draft, clientID: Self.clientID)
        }
        // The failed send stored nothing.
        #expect(try await friendMessages(repository).count == 3)

        let retried = try await repository.sendVoiceMessage(
            handle: "@friend", draft: Self.draft, clientID: Self.clientID)
        let second = try await repository.sendVoiceMessage(handle: "@friend", draft: Self.draft, clientID: UUID())

        #expect(retried.clientID == Self.clientID)
        #expect(retried.voice == ChatVoice(durationMs: 12_000))
        #expect(second.voice == ChatVoice(durationMs: 12_000))
        let after = try await friendMessages(repository)
        #expect(after.count == 5)
        #expect(after.first == second)
    }

    @Test func aTextSendAndAVoiceSendShareTheOneSendThatFails() async throws {
        let repository = UITestChatRepository(failsOnce: true)

        await #expect(throws: ChatError.serverError(503)) {
            _ = try await repository.sendMessage(
                handle: "@friend", body: "First", language: nil, clientID: Self.clientID)
        }
        // The voice message that follows is no longer the first send.
        let sent = try await repository.sendVoiceMessage(handle: "@friend", draft: Self.draft, clientID: UUID())

        #expect(sent.voice == ChatVoice(durationMs: 12_000))
        #expect(try await friendMessages(repository).count == 4)
    }
}
