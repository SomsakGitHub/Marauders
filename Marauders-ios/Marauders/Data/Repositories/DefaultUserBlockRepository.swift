//
//  DefaultUserBlockRepository.swift
//  Marauders
//

import Foundation

struct DefaultUserBlockRepository: UserBlockRepository {
    private let apiClient: ModerationAPIClient

    init(apiClient: ModerationAPIClient) {
        self.apiClient = apiClient
    }

    func setBlocked(_ blocked: Bool, handle: String) async throws {
        try await apiClient.setBlocked(blocked, handle: handle)
    }

    func blockedAccounts() async throws -> [BlockedAccount] {
        try await apiClient.blockedAccounts()
    }
}
