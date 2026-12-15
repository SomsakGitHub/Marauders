//
//  AppCoordinatorTests.swift
//  MaraudersTests
//

import Foundation
import Testing

@testable import Marauders

@MainActor
struct AppCoordinatorTests {
    @Test func uploadCompletedReloadsFeedAndShowsFeedTab() async {
        let router = AppRouter()
        router.showUpload()

        let repo = MockFeedRepositoryForCoordinator()
        repo.nextResult = .success(
            FeedPage(
                items: [FeedVideo(streamURL: URL(string: "https://example.com/a.mp4")!)],
                hasMore: false
            )
        )
        let feedVM = VideoFeedViewModel(fetchFeed: FetchFeedUseCase(repository: repo))
        let uploadVM = UploadVideoViewModel(prepareVideo: PrepareVideoForUploadUseCase(exporter: FailingExporter()))

        let coordinator = AppCoordinator(
            router: router,
            feedViewModel: feedVM,
            uploadViewModel: uploadVM
        )
        await coordinator.handleUploadCompleted()

        #expect(router.selectedTab == .feed)
        #expect(feedVM.videos.count == 1)
    }

    /// The feed shows the viewer's own clips, so after an upload it brings the new clip into view.
    @Test func uploadCompletedFocusesTheUploadedClip() async {
        let router = AppRouter()
        router.showUpload()
        let older = FeedVideo(streamURL: URL(string: "https://example.com/older.mp4")!)
        let uploaded = FeedVideo(streamURL: URL(string: "https://example.com/new.mp4")!, authorName: "@me")
        let repo = MockFeedRepositoryForCoordinator()
        repo.nextResult = .success(FeedPage(items: [uploaded, older], hasMore: false))
        let feedVM = VideoFeedViewModel(fetchFeed: FetchFeedUseCase(repository: repo))
        let uploadVM = UploadVideoViewModel(prepareVideo: PrepareVideoForUploadUseCase(exporter: FailingExporter()))
        let coordinator = AppCoordinator(router: router, feedViewModel: feedVM, uploadViewModel: uploadVM)

        await coordinator.handleUploadCompleted(uploaded: uploaded)

        #expect(router.selectedTab == .feed)
        #expect(feedVM.videos.first?.id == uploaded.id)
        #expect(feedVM.focusVideoID == uploaded.id)
    }

    /// A ranked page of the feed need not hold the clip the viewer has just uploaded, so the upload puts it first
    /// itself and brings it into view.
    @Test func uploadCompletedPutsTheUploadedClipFirstEvenWhenThePageLeftItOut() async {
        let router = AppRouter()
        let other = FeedVideo(streamURL: URL(string: "https://example.com/other.mp4")!)
        let uploaded = FeedVideo(streamURL: URL(string: "https://example.com/new.mp4")!, authorName: "@me")
        let repo = MockFeedRepositoryForCoordinator()
        repo.nextResult = .success(FeedPage(items: [other], hasMore: false))
        let feedVM = VideoFeedViewModel(fetchFeed: FetchFeedUseCase(repository: repo))
        let uploadVM = UploadVideoViewModel(prepareVideo: PrepareVideoForUploadUseCase(exporter: FailingExporter()))
        let coordinator = AppCoordinator(router: router, feedViewModel: feedVM, uploadViewModel: uploadVM)

        await coordinator.handleUploadCompleted(uploaded: uploaded)

        #expect(router.selectedTab == .feed)
        #expect(feedVM.videos.map(\.id) == [uploaded.id, other.id])
        #expect(feedVM.focusVideoID == uploaded.id)
    }

    @Test func uploadCompletedMovesAClipTheReloadReturnedLowerDownToTheFront() async {
        let router = AppRouter()
        let other = FeedVideo(streamURL: URL(string: "https://example.com/other.mp4")!)
        let uploaded = FeedVideo(streamURL: URL(string: "https://example.com/new.mp4")!, authorName: "@me")
        let repo = MockFeedRepositoryForCoordinator()
        repo.nextResult = .success(FeedPage(items: [other, uploaded], hasMore: false))
        let feedVM = VideoFeedViewModel(fetchFeed: FetchFeedUseCase(repository: repo))
        let uploadVM = UploadVideoViewModel(prepareVideo: PrepareVideoForUploadUseCase(exporter: FailingExporter()))
        let coordinator = AppCoordinator(router: router, feedViewModel: feedVM, uploadViewModel: uploadVM)

        await coordinator.handleUploadCompleted(uploaded: uploaded)

        #expect(feedVM.videos.map(\.id) == [uploaded.id, other.id])
        #expect(feedVM.focusVideoID == uploaded.id)
    }

    /// A feed that could not be loaded has no list for the clip to lead; the next load brings it in.
    @Test func uploadCompletedLeavesAFeedThatFailedToLoadAlone() async {
        let router = AppRouter()
        router.showUpload()
        let repo = MockFeedRepositoryForCoordinator()
        repo.nextResult = .failure(StubError.feedFailed)
        let feedVM = VideoFeedViewModel(fetchFeed: FetchFeedUseCase(repository: repo))
        let uploadVM = UploadVideoViewModel(prepareVideo: PrepareVideoForUploadUseCase(exporter: FailingExporter()))
        let coordinator = AppCoordinator(router: router, feedViewModel: feedVM, uploadViewModel: uploadVM)

        await coordinator.handleUploadCompleted(
            uploaded: FeedVideo(streamURL: URL(string: "https://example.com/new.mp4")!))

        #expect(feedVM.videos.isEmpty)
        #expect(feedVM.focusVideoID == nil)
        #expect(router.selectedTab == .feed)
    }

    @Test func openClipInFeedFocusesVideoAndShowsFeedTab() async {
        let router = AppRouter()
        let videoID = UUID(uuidString: "11111111-2222-3333-4444-555555555555")!
        let repo = MockFeedRepositoryForCoordinator()
        repo.nextResult = .success(
            FeedPage(
                items: [
                    FeedVideo(
                        id: videoID,
                        streamURL: URL(string: "https://example.com/a.mp4")!,
                        latitude: 13.7,
                        longitude: 100.5
                    )
                ],
                hasMore: false
            )
        )
        let feedVM = VideoFeedViewModel(fetchFeed: FetchFeedUseCase(repository: repo))
        let uploadVM = UploadVideoViewModel(prepareVideo: PrepareVideoForUploadUseCase(exporter: FailingExporter()))
        let coordinator = AppCoordinator(
            router: router,
            feedViewModel: feedVM,
            uploadViewModel: uploadVM
        )

        await coordinator.openClipInFeed(videoID: videoID)

        #expect(router.selectedTab == .feed)
        #expect(feedVM.focusVideoID == videoID)
    }

    @Test func openClipInFeedPaginatesUntilClipIsLoaded() async {
        let router = AppRouter()
        let firstID = UUID(uuidString: "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa")!
        let targetID = UUID(uuidString: "11111111-2222-3333-4444-555555555555")!

        let repo = PagingFeedRepositoryForCoordinator(firstID: firstID, targetID: targetID)
        let feedVM = VideoFeedViewModel(
            fetchFeed: FetchFeedUseCase(repository: repo, defaultLimit: 1)
        )
        await feedVM.reload()

        let uploadVM = UploadVideoViewModel(prepareVideo: PrepareVideoForUploadUseCase(exporter: FailingExporter()))
        let coordinator = AppCoordinator(
            router: router,
            feedViewModel: feedVM,
            uploadViewModel: uploadVM
        )

        await coordinator.openClipInFeed(videoID: targetID)

        #expect(router.selectedTab == .feed)
        #expect(feedVM.focusVideoID == targetID)
        #expect(feedVM.videos.contains(where: { $0.id == targetID }))
    }

    /// The viewer's own new clip is held to the filters like any other post and may not match them, yet the upload puts it
    /// first and brings it into view: the filters are cleared first, so that it leads the ordinary feed.
    @Test func uploadCompletedClearsTheFeedFilters() async throws {
        let router = AppRouter()
        let older = FeedVideo(streamURL: URL(string: "https://example.com/older.mp4")!)
        let uploaded = FeedVideo(streamURL: URL(string: "https://example.com/new.mp4")!, authorName: "@me")
        let repo = RecordingFeedRepository(result: .success(FeedPage(items: [older], hasMore: false)))
        let feedVM = VideoFeedViewModel(fetchFeed: FetchFeedUseCase(repository: repo))
        let uploadVM = UploadVideoViewModel(prepareVideo: PrepareVideoForUploadUseCase(exporter: FailingExporter()))
        let coordinator = AppCoordinator(router: router, feedViewModel: feedVM, uploadViewModel: uploadVM)
        await feedVM.reload()
        await feedVM.setSexFilter(.female)
        await feedVM.setCountryFilter("TH")
        #expect(feedVM.isFiltering)
        repo.result = .success(FeedPage(items: [uploaded, older], hasMore: false))

        await coordinator.handleUploadCompleted(uploaded: uploaded)

        #expect(!feedVM.isFiltering)
        #expect(feedVM.sexFilter == nil)
        #expect(feedVM.countryFilter == nil)
        let lastSex = try #require(repo.sexes.last)
        let lastCountry = try #require(repo.countries.last)
        #expect(lastSex == nil, "the last request still asked for a sex")
        #expect(lastCountry == nil, "the last request still asked for a country")
        #expect(feedVM.videos.map(\.id) == [uploaded.id, older.id])
        #expect(feedVM.focusVideoID == uploaded.id)
        #expect(router.selectedTab == .feed)
    }

    /// A clip opened from the map or a profile may be one the filter leaves out: the filters are cleared first, so the clip
    /// is on the feed the viewer is taken to.
    @Test func openClipInFeedClearsTheFilters() async throws {
        let router = AppRouter()
        let videoID = UUID(uuidString: "11111111-2222-3333-4444-555555555555")!
        let target = FeedVideo(id: videoID, streamURL: URL(string: "https://example.com/target.mp4")!)
        let filtered = FeedVideo(streamURL: URL(string: "https://example.com/filtered.mp4")!)
        let repo = RecordingFeedRepository(result: .success(FeedPage(items: [filtered], hasMore: false)))
        let feedVM = VideoFeedViewModel(fetchFeed: FetchFeedUseCase(repository: repo))
        let uploadVM = UploadVideoViewModel(prepareVideo: PrepareVideoForUploadUseCase(exporter: FailingExporter()))
        let coordinator = AppCoordinator(router: router, feedViewModel: feedVM, uploadViewModel: uploadVM)
        await feedVM.reload()
        await feedVM.setSexFilter(.female)
        #expect(feedVM.isFiltering)
        repo.result = .success(FeedPage(items: [filtered, target], hasMore: false))

        await coordinator.openClipInFeed(videoID: videoID)

        #expect(!feedVM.isFiltering)
        let lastSex = try #require(repo.sexes.last)
        let lastCountry = try #require(repo.countries.last)
        #expect(lastSex == nil, "the last request still asked for a sex")
        #expect(lastCountry == nil, "the last request still asked for a country")
        #expect(feedVM.videos.contains(where: { $0.id == videoID }))
        #expect(feedVM.focusVideoID == videoID)
        #expect(router.selectedTab == .feed)
    }
}

private final class PagingFeedRepositoryForCoordinator: FeedRepository, @unchecked Sendable {
    let firstID: UUID
    let targetID: UUID

    init(firstID: UUID, targetID: UUID) {
        self.firstID = firstID
        self.targetID = targetID
    }

    func fetchFeed(limit: Int, cursor: UUID?) async throws -> FeedPage {
        if cursor == nil {
            return FeedPage(
                items: [
                    FeedVideo(id: firstID, streamURL: URL(string: "https://example.com/1.mp4")!)
                ],
                hasMore: true
            )
        }
        return FeedPage(
            items: [
                FeedVideo(
                    id: targetID,
                    streamURL: URL(string: "https://example.com/target.mp4")!,
                    latitude: 13.7,
                    longitude: 100.5
                )
            ],
            hasMore: false
        )
    }
}

private final class MockFeedRepositoryForCoordinator: FeedRepository, @unchecked Sendable {
    var nextResult: Result<FeedPage, Error> = .success(FeedPage(items: [], hasMore: false))

    func fetchFeed(limit: Int, cursor: UUID?) async throws -> FeedPage {
        try nextResult.get()
    }
}

private struct FailingExporter: VideoExporting {
    func mp4URLForUpload(from sourceURL: URL) async throws -> URL {
        throw URLError(.cannotOpenFile)
    }
}
