//
//  DefaultChatRepository.swift
//  Marauders
//

import Foundation

struct DefaultChatRepository: ChatRepository, ChatVoiceRepository {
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

    func sendMessage(handle: String, body: String, language: String?, clientID: UUID) async throws -> ChatMessage {
        try await apiClient.sendMessage(handle: handle, body: body, language: language, clientID: clientID)
    }

    func markRead(handle: String, throughMessageID: UUID) async throws {
        try await apiClient.markRead(handle: handle, throughMessageID: throughMessageID)
    }

    func sendVoiceMessage(handle: String, draft: ChatVoiceDraft, clientID: UUID) async throws -> ChatMessage {
        try await apiClient.sendVoiceMessage(handle: handle, draft: draft, clientID: clientID)
    }

    func downloadVoiceAudio(handle: String, messageID: UUID) async throws -> Data {
        try await apiClient.downloadVoiceAudio(handle: handle, messageID: messageID)
    }
}
