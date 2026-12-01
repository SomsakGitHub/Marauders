//
//  ChatUseCases.swift
//  Marauders
//

import Foundation

struct LoadChatInboxUseCase {
    private let repository: ChatRepository

    init(repository: ChatRepository) {
        self.repository = repository
    }

    func execute() async throws -> ChatInbox {
        try await repository.fetchInbox()
    }
}

struct LoadChatUnreadCountUseCase {
    private let repository: ChatRepository

    init(repository: ChatRepository) {
        self.repository = repository
    }

    func execute() async throws -> Int {
        try await repository.fetchUnreadCount()
    }
}

struct LoadChatMessagesUseCase {
    private let repository: ChatRepository

    init(repository: ChatRepository) {
        self.repository = repository
    }

    /// One page of the conversation with `handle`, newest first: the newest one, or with `before` the one that is older
    /// than that message, or with `after` the messages that are newer than it.
    func execute(handle: String, before: UUID? = nil, after: UUID? = nil, limit: Int = ChatRules.pageSize)
        async throws -> ChatMessagePage
    {
        try await repository.fetchMessages(handle: handle, before: before, after: after, limit: limit)
    }
}

struct SendChatMessageUseCase {
    private let repository: ChatRepository

    init(repository: ChatRepository) {
        self.repository = repository
    }

    /// Sends `body` after trimming it. Throws `ChatError.invalidBody` without a request when nothing a reader could see
    /// is left or it is longer than `ChatRules.maxCharacters`.
    func execute(handle: String, body: String, clientID: UUID) async throws -> ChatMessage {
        guard let text = ChatRules.normalized(body) else { throw ChatError.invalidBody }
        return try await repository.sendMessage(handle: handle, body: text, clientID: clientID)
    }
}

struct MarkChatReadUseCase {
    private let repository: ChatRepository

    init(repository: ChatRepository) {
        self.repository = repository
    }

    func execute(handle: String, throughMessageID: UUID) async throws {
        try await repository.markRead(handle: handle, throughMessageID: throughMessageID)
    }
}
