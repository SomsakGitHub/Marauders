//
//  DefaultFeedRepository.swift
//  Marauders
//

import Foundation

struct DefaultFeedRepository: FeedRepository {
    private let apiClient: FeedAPIClient

    init(apiClient: FeedAPIClient) {
        self.apiClient = apiClient
    }

    func fetchMapClips(limit: Int, country: String?) async throws -> FeedPage {
        try await apiClient.fetchFeed(limit: limit, country: country, forMap: true)
    }

    func fetchFeed(limit: Int, cursor: UUID?) async throws -> FeedPage {
        try await apiClient.fetchFeed(limit: limit, cursor: cursor)
    }

    func fetchFeed(limit: Int, cursor: UUID?, country: String?) async throws -> FeedPage {
        try await apiClient.fetchFeed(limit: limit, cursor: cursor, country: country)
    }

    func fetchFeed(limit: Int, cursor: UUID?, country: String?, seed: UInt32?) async throws -> FeedPage {
        try await fetchFeed(limit: limit, cursor: cursor, country: country, seed: seed, position: nil)
    }

    func fetchFeed(limit: Int, cursor: UUID?, country: String?, seed: UInt32?, position: ViewerPosition?) async throws
        -> FeedPage
    {
        try await fetchFeed(limit: limit, cursor: cursor, country: country, sex: nil, seed: seed, position: position)
    }

    func fetchFeed(
        limit: Int, cursor: UUID?, country: String?, sex: ProfileSex?, seed: UInt32?, position: ViewerPosition?
    ) async throws -> FeedPage {
        try await apiClient.fetchFeed(
            limit: limit, cursor: cursor, country: country, sex: sex, seed: seed, position: position)
    }
}
