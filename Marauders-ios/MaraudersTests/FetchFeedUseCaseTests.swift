//
//  FetchFeedUseCaseTests.swift
//  MaraudersTests
//

import Foundation
import Testing

@testable import Marauders

@MainActor
struct FetchFeedUseCaseTests {
    @Test func executeUsesDefaultLimitAndNoCursor() async throws {
        let repository = RecordingFeedRepository(
            result: .success(FeedPage(items: [], hasMore: true))
        )
        let useCase = FetchFeedUseCase(repository: repository, defaultLimit: 7)

        _ = try await useCase.execute()

        #expect(repository.fetchCount == 1)
        #expect(repository.lastLimit == 7)
        #expect(repository.lastCursor == nil)
    }

    @Test func executeOverridesLimitAndForwardsCursor() async throws {
        let cursor = UUID()
        let repository = RecordingFeedRepository(
            result: .success(FeedPage(items: [], hasMore: false))
        )
        let useCase = FetchFeedUseCase(repository: repository, defaultLimit: 20)

        _ = try await useCase.execute(limit: 3, cursor: cursor)

        #expect(repository.lastLimit == 3)
        #expect(repository.lastCursor == cursor)
    }

    @Test func executeForwardsCountryFilter() async throws {
        let repository = RecordingFeedRepository(
            result: .success(FeedPage(items: [], hasMore: false))
        )
        let useCase = FetchFeedUseCase(repository: repository)

        _ = try await useCase.execute(country: "TH")

        #expect(repository.lastCountry == "TH")
    }

    @Test func executeReturnsRepositoryPage() async throws {
        let video = FeedVideo(streamURL: URL(string: "https://example.com/v.mp4")!)
        let page = FeedPage(items: [video], hasMore: false)
        let useCase = FetchFeedUseCase(
            repository: RecordingFeedRepository(result: .success(page))
        )

        let result = try await useCase.execute()

        #expect(result == page)
    }

    @Test func executePropagatesRepositoryError() async {
        let useCase = FetchFeedUseCase(
            repository: RecordingFeedRepository(result: .failure(StubError.feedFailed))
        )

        await #expect(throws: StubError.feedFailed) {
            _ = try await useCase.execute()
        }
    }

    @Test func executeForwardsTheSeed() async throws {
        let repository = RecordingFeedRepository(result: .success(FeedPage(items: [], hasMore: false)))

        _ = try await FetchFeedUseCase(repository: repository).execute(seed: 99)

        #expect(repository.seeds == [99])
    }

    @Test func executeSendsNoSeedByDefaultAndTheMapNeverDoes() async throws {
        let repository = RecordingFeedRepository(result: .success(FeedPage(items: [], hasMore: false)))
        let useCase = FetchFeedUseCase(repository: repository)

        _ = try await useCase.execute()
        _ = try await useCase.executeMap()

        #expect(repository.seeds == [nil, nil])
    }

    @Test func aRepositoryThatDoesNotRankStillAnswersWhenAskedWithASeed() async throws {
        let page = try await FetchFeedUseCase(repository: OnlyTheBasicMethod()).execute(seed: 5)

        #expect(page.hasMore)
    }

    @Test func executeForwardsThePosition() async throws {
        let repository = RecordingFeedRepository(result: .success(FeedPage(items: [], hasMore: false)))
        let position = ViewerPosition(latitude: 13.76, longitude: 100.5)

        _ = try await FetchFeedUseCase(repository: repository).execute(seed: 99, position: position)

        #expect(repository.seeds == [99])
        #expect(repository.positions == [position])
    }

    @Test func executeSendsNoPositionByDefaultAndTheMapNeverDoes() async throws {
        let repository = RecordingFeedRepository(result: .success(FeedPage(items: [], hasMore: false)))
        let useCase = FetchFeedUseCase(repository: repository)

        _ = try await useCase.execute()
        _ = try await useCase.executeMap()

        #expect(repository.positions == [nil, nil])
    }

    @Test func aRepositoryThatDoesNotRankStillAnswersWhenAskedWithAPosition() async throws {
        let position = ViewerPosition(latitude: 13.76, longitude: 100.5)

        let page = try await FetchFeedUseCase(repository: OnlyTheBasicMethod()).execute(seed: 5, position: position)

        #expect(page.hasMore)
    }
}

/// A repository with the one method every double had until the feed took a seed: asked with a seed, it answers anyway.
private struct OnlyTheBasicMethod: FeedRepository {
    func fetchFeed(limit: Int, cursor: UUID?) async throws -> FeedPage { FeedPage(items: [], hasMore: true) }
}
