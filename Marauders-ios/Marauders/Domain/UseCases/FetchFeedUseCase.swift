//
//  FetchFeedUseCase.swift
//  Marauders
//

import Foundation

struct FetchFeedUseCase: Sendable {
    private let repository: FeedRepository
    private let defaultLimit: Int

    init(repository: FeedRepository, defaultLimit: Int = 20) {
        self.repository = repository
        self.defaultLimit = defaultLimit
    }

    func executeMap(limit: Int? = nil, country: String? = nil) async throws -> FeedPage {
        try await repository.fetchMapClips(limit: limit ?? defaultLimit, country: country)
    }

    /// `sex` keeps only the posts of authors of that sex (`nil`: every author). `seed` is the launch's ranking seed and
    /// `position` where the viewer was when the app opened; the map (`executeMap`) never sends any of the three.
    func execute(
        limit: Int? = nil, cursor: UUID? = nil, country: String? = nil, sex: ProfileSex? = nil, seed: UInt32? = nil,
        position: ViewerPosition? = nil
    ) async throws -> FeedPage {
        try await repository.fetchFeed(
            limit: limit ?? defaultLimit,
            cursor: cursor,
            country: country,
            sex: sex,
            seed: seed,
            position: position
        )
    }
}
