//
//  ChatUseCaseTests.swift
//  Marauders
//

import Foundation
import Testing

@testable import Marauders

@MainActor
struct ChatUseCaseTests {
    private static let clientID = UUID(uuidString: "11111111-2222-4333-8444-555555555555")!
    private static let messageID = UUID(uuidString: "66666666-7777-4888-9999-000000000000")!
    private static let cursor = UUID(uuidString: "99999999-8888-4777-8666-555555555555")!

    // MARK: - Sending

    @Test func sendRemovesSurroundingWhitespaceAndPassesTheHandleAndTheClientID() async throws {
        let repository = StubChatRepository()

        _ = try await SendChatMessageUseCase(repository: repository)
            .execute(handle: "@alice", body: "  hi\nthere \n", clientID: Self.clientID)

        #expect(repository.sends.map(\.handle) == ["@alice"])
        #expect(repository.sends.map(\.body) == ["hi\nthere"])
        #expect(repository.sends.map(\.clientID) == [Self.clientID])
    }

    /// "Hi" is the case this is for: the recognizer cannot name it, so the sender's iPhone says what it is set to.
    @Test func sendReportsTheLanguageOfTheIPhoneForAShortText() async throws {
        let repository = StubChatRepository()

        _ = try await SendChatMessageUseCase(repository: repository, preferredLanguages: { ["en-US"] })
            .execute(handle: "@alice", body: "  Hi \n", clientID: Self.clientID)

        #expect(repository.sends.map(\.language) == ["en"])
    }

    @Test func sendReportsTheLanguageOfTheWordsWhenTheRecognizerIsSureOfThem() async throws {
        let repository = StubChatRepository()

        _ = try await SendChatMessageUseCase(repository: repository, preferredLanguages: { ["en-US"] })
            .execute(handle: "@alice", body: "สวัสดีครับ วันนี้เป็นอย่างไรบ้าง", clientID: Self.clientID)

        #expect(repository.sends.map(\.language) == ["th"])
    }

    @Test func sendReportsNoLanguageForTextWithoutWords() async throws {
        let repository = StubChatRepository()

        _ = try await SendChatMessageUseCase(repository: repository, preferredLanguages: { ["en-US"] })
            .execute(handle: "@alice", body: "👍👍👍", clientID: Self.clientID)

        #expect(repository.sends.map(\.language) == [nil])
    }

    @Test func sendReturnsTheMessageTheRepositoryStored() async throws {
        let stored = ChatMessage(id: Self.messageID, body: "stored", fromViewer: true, clientID: Self.clientID)
        let repository = StubChatRepository(sendResults: [.success(stored)])

        let sent = try await SendChatMessageUseCase(repository: repository)
            .execute(handle: "@alice", body: "hello", clientID: Self.clientID)

        #expect(sent == stored)
    }

    @Test func textWithNothingVisibleIsRefusedWithoutARequest() async {
        for body in ["", "   \n", "\u{200B}\u{FE0F}", "\u{2800}", "\u{FFFC}"] {
            let repository = StubChatRepository()

            await #expect(throws: ChatError.invalidBody) {
                _ = try await SendChatMessageUseCase(repository: repository)
                    .execute(handle: "@alice", body: body, clientID: Self.clientID)
            }

            #expect(repository.sends.isEmpty)
        }
    }

    /// RF 1: the limit is counted in code points, so 1,001 of them are refused whichever way they are written.
    @Test func aBodyOverTheLimitIsRefusedWithoutARequest() async {
        let tooLong = [
            String(repeating: "x", count: 1001),
            String(repeating: "😀", count: 1001),
            String(repeating: "ที่", count: 334),
        ]
        for body in tooLong {
            let repository = StubChatRepository()

            await #expect(throws: ChatError.invalidBody) {
                _ = try await SendChatMessageUseCase(repository: repository)
                    .execute(handle: "@alice", body: body, clientID: Self.clientID)
            }

            #expect(repository.sends.isEmpty)
        }
    }

    @Test func aBodyOfExactlyTheLimitIsSent() async throws {
        let repository = StubChatRepository()
        let atLimit = String(repeating: "😀", count: 1000)

        _ = try await SendChatMessageUseCase(repository: repository)
            .execute(handle: "@alice", body: atLimit, clientID: Self.clientID)

        #expect(repository.sends.map(\.body) == [atLimit])
    }

    @Test func aRefusalOfTheRepositoryIsPassedOnAsItIs() async {
        let repository = StubChatRepository(sendResults: [.failure(ChatError.notMutual)])

        await #expect(throws: ChatError.notMutual) {
            _ = try await SendChatMessageUseCase(repository: repository)
                .execute(handle: "@alice", body: "hello", clientID: Self.clientID)
        }

        #expect(repository.sends.count == 1)
    }

    // MARK: - Reading

    @Test func theInboxComesFromTheRepository() async throws {
        let last = ChatMessage(body: "hi")
        let inbox = ChatInbox(
            items: [ChatConversation(handle: "@alice", avatarURL: nil, lastMessage: last, isUnread: true)],
            unreadCount: 1
        )
        let repository = StubChatRepository(inboxResults: [.success(inbox)])

        let loaded = try await LoadChatInboxUseCase(repository: repository).execute()

        #expect(loaded == inbox)
        #expect(repository.inboxFetchCount == 1)
    }

    @Test func theUnreadCountComesFromTheRepository() async throws {
        let repository = StubChatRepository(unreadResults: [.success(4)])

        let count = try await LoadChatUnreadCountUseCase(repository: repository).execute()

        #expect(count == 4)
        #expect(repository.unreadFetchCount == 1)
    }

    @Test func messagesAreAskedForWithTheArgumentsGiven() async throws {
        let page = ChatMessagePage(items: [ChatMessage(body: "older")], hasMore: true, canSend: false)
        let repository = StubChatRepository(fetchResults: [.success(page)])

        let loaded = try await LoadChatMessagesUseCase(repository: repository)
            .execute(handle: "@alice", before: Self.cursor, after: nil, limit: 10)

        #expect(loaded == page)
        #expect(repository.fetches.map(\.handle) == ["@alice"])
        #expect(repository.fetches.map(\.before) == [Self.cursor])
        #expect(repository.fetches.map(\.after) == [nil])
        #expect(repository.fetches.map(\.limit) == [10])
    }

    @Test func theNewerFormOfTheRequestPassesItsCursorToo() async throws {
        let repository = StubChatRepository()

        _ = try await LoadChatMessagesUseCase(repository: repository)
            .execute(handle: "@alice", after: Self.cursor)

        #expect(repository.fetches.map(\.before) == [nil])
        #expect(repository.fetches.map(\.after) == [Self.cursor])
    }

    @Test func messagesAreAskedForOnePageOfThirtyByDefault() async throws {
        let repository = StubChatRepository()

        _ = try await LoadChatMessagesUseCase(repository: repository).execute(handle: "@alice")

        #expect(repository.fetches.map(\.before) == [nil])
        #expect(repository.fetches.map(\.after) == [nil])
        #expect(repository.fetches.map(\.limit) == [30])
    }

    @Test func aFailedLoadIsPassedOnAsItIs() async {
        let repository = StubChatRepository(
            inboxResults: [.failure(ChatError.serverError(503))],
            unreadResults: [.failure(ChatError.rateLimited)],
            fetchResults: [.failure(ChatError.notFound)]
        )

        await #expect(throws: ChatError.serverError(503)) {
            _ = try await LoadChatInboxUseCase(repository: repository).execute()
        }
        await #expect(throws: ChatError.rateLimited) {
            _ = try await LoadChatUnreadCountUseCase(repository: repository).execute()
        }
        await #expect(throws: ChatError.notFound) {
            _ = try await LoadChatMessagesUseCase(repository: repository).execute(handle: "@alice")
        }
    }

    // MARK: - Marking read

    @Test func markReadPassesTheHandleAndTheMessage() async throws {
        let repository = StubChatRepository()

        try await MarkChatReadUseCase(repository: repository)
            .execute(handle: "@alice", throughMessageID: Self.messageID)

        #expect(repository.reads.map(\.handle) == ["@alice"])
        #expect(repository.reads.map(\.messageID) == [Self.messageID])
    }

    @Test func aFailedMarkReadIsPassedOnAsItIs() async {
        let repository = StubChatRepository()
        repository.readResult = .failure(ChatError.notFound)

        await #expect(throws: ChatError.notFound) {
            try await MarkChatReadUseCase(repository: repository)
                .execute(handle: "@alice", throughMessageID: Self.messageID)
        }
    }
}
