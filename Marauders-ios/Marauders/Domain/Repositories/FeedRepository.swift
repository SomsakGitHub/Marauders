//
//  FeedRepository.swift
//  Marauders
//

import Foundation

protocol FeedRepository: Sendable {
    func fetchMapClips(limit: Int, country: String?) async throws -> FeedPage
    func fetchFeed(limit: Int, cursor: UUID?) async throws -> FeedPage

    /// Optional country filter (ISO 3166-1 alpha-2); `nil` returns every country.
    func fetchFeed(limit: Int, cursor: UUID?, country: String?) async throws -> FeedPage

    /// `seed` asks for the weighted shuffle of one launch: the same seed on every page of it gives one order. `nil`
    /// asks for newest first.
    func fetchFeed(limit: Int, cursor: UUID?, country: String?, seed: UInt32?) async throws -> FeedPage

    /// `position` is where the viewer was when the app opened: with a seed, the clips people like most near it lead the
    /// shuffle. `nil` asks for the shuffle alone.
    func fetchFeed(limit: Int, cursor: UUID?, country: String?, seed: UInt32?, position: ViewerPosition?) async throws
        -> FeedPage

    /// `sex` keeps only the posts of authors who show that sex on their profile. `nil` asks for every author, those who
    /// show none included.
    func fetchFeed(
        limit: Int, cursor: UUID?, country: String?, sex: ProfileSex?, seed: UInt32?, position: ViewerPosition?
    ) async throws -> FeedPage
}

extension FeedRepository {
    func fetchMapClips(limit: Int, country: String?) async throws -> FeedPage {
        try await fetchFeed(limit: limit, cursor: nil, country: country)
    }

    /// Default: ignore the country filter (simple stubs / non-filtering repositories).
    func fetchFeed(limit: Int, cursor: UUID?, country: String?) async throws -> FeedPage {
        try await fetchFeed(limit: limit, cursor: cursor)
    }

    /// Default: ignore the seed (stubs and the UI tests' repository, which have one order of their own).
    func fetchFeed(limit: Int, cursor: UUID?, country: String?, seed: UInt32?) async throws -> FeedPage {
        try await fetchFeed(limit: limit, cursor: cursor, country: country)
    }

    /// Default: ignore the position, as the seed above (stubs and the UI tests' repository).
    func fetchFeed(limit: Int, cursor: UUID?, country: String?, seed: UInt32?, position: ViewerPosition?) async throws
        -> FeedPage
    {
        try await fetchFeed(limit: limit, cursor: cursor, country: country, seed: seed)
    }

    /// Default: ignore the sex, as the position above (stubs that do not filter; the UI tests' repository implements
    /// this overload itself and filters its fixture by the sex and the country).
    func fetchFeed(
        limit: Int, cursor: UUID?, country: String?, sex: ProfileSex?, seed: UInt32?, position: ViewerPosition?
    ) async throws -> FeedPage {
        try await fetchFeed(limit: limit, cursor: cursor, country: country, seed: seed, position: position)
    }
}
