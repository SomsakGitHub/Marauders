//
//  DefaultChatRepository.swift
//  Marauders
//

import Foundation

struct DefaultChatRepository: ChatRepository {
    private let apiClient: ChatAPIClient

    init(apiClient: ChatAPIClient) {
        self.apiClient = apiClient
    }

    func fetchInbox() async throws -> ChatInbox {
        try await apiClient.fetchInbox()
    }

    func fetchUnreadCount() async throws -> Int {
        try await apiClient.fetchUnreadCount()
    }

    func fetchMessages(handle: String, before: UUID?, after: UUID?, limit: Int) async throws -> ChatMessagePage {
        try await apiClient.fetchMessages(handle: handle, before: before, after: after, limit: limit)
    }

    func sendMessage(handle: String, body: String, clientID: UUID) async throws -> ChatMessage {
        try await apiClient.sendMessage(handle: handle, body: body, clientID: clientID)
    }

    func markRead(handle: String, throughMessageID: UUID) async throws {
        try await apiClient.markRead(handle: handle, throughMessageID: throughMessageID)
    }
}
