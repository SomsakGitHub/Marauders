import Foundation
import Testing

@testable import Marauders

@MainActor
private final class MemoryStartupCache: FeedStartupCaching {
    let clips: [FeedVideo]
    init(_ clips: [FeedVideo]) { self.clips = clips }
    func cachedVideos() async -> [FeedVideo] { clips }
    private(set) var stored: [FeedVideo] = []
    private(set) var storeCount = 0
    private var storedSignal: CheckedContinuation<Void, Never>?
    func store(_ videos: [FeedVideo]) async {
        stored = videos
        storeCount += 1
        storedSignal?.resume()
        storedSignal = nil
    }
    func waitForStore() async {
        if storeCount > 0 { return }
        await withCheckedContinuation { storedSignal = $0 }
    }
}

// A class, not an actor: Swift 6.4 does not let an actor conform to this MainActor-isolated protocol.
private final class StartupRefreshGate: FeedRepository, @unchecked Sendable {
    let page: FeedPage
    private var waiting: CheckedContinuation<Void, Never>?
    private var started: CheckedContinuation<Void, Never>?
    init(page: FeedPage) { self.page = page }
    func fetchFeed(limit: Int, cursor: UUID?) async throws -> FeedPage {
        await withCheckedContinuation { continuation in
            waiting = continuation
            started?.resume()
            started = nil
        }
        return page
    }
    func waitForRequest() async {
        if waiting != nil { return }
        await withCheckedContinuation { started = $0 }
    }
    func release() { waiting?.resume(); waiting = nil }
}

@MainActor
struct CachedFeedStartupTests {
    /// A cached clip stays where it is on screen, but shows what the server says about it now.
    @Test func cachedClipShowsTheServersCurrentHandleAfterTheRefresh() async throws {
        let id = UUID()
        let url = URL(string: "https://example.com/cached.mp4")!
        let stale = FeedVideo(id: id, streamURL: url, authorName: "@old")
        let current = FeedVideo(id: id, streamURL: url, authorName: "@new")
        let fresh = FeedVideo(streamURL: URL(string: "https://example.com/fresh.mp4")!)
        let repository = StartupRefreshGate(page: FeedPage(items: [fresh, current], hasMore: false))
        let viewModel = VideoFeedViewModel(
            fetchFeed: FetchFeedUseCase(repository: repository),
            startupCache: MemoryStartupCache([stale]))
        await viewModel.loadIfNeeded()
        #expect(viewModel.videos == [stale])
        await repository.waitForRequest()
        repository.release()
        let deadline = ContinuousClock.now + .seconds(2)
        while viewModel.videos.count == 1 && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(viewModel.videos.map(\.id) == [id, fresh.id])
        #expect(viewModel.videos.first?.authorName == "@new")
    }

    @Test func restoresWithoutWaitingForNetworkAndKeepsDisplayedClipOnRefresh() async throws {
        let cached = FeedVideo(streamURL: URL(string: "https://example.com/cached.mp4")!)
        let fresh = FeedVideo(streamURL: URL(string: "https://example.com/fresh.mp4")!)
        let repository = StartupRefreshGate(page: FeedPage(items: [fresh, cached], hasMore: false))
        let viewModel = VideoFeedViewModel(
            fetchFeed: FetchFeedUseCase(repository: repository),
            startupCache: MemoryStartupCache([cached]))
        await viewModel.loadIfNeeded()
        #expect(viewModel.videos == [cached])
        #expect(viewModel.restoredStartupCache)
        #expect(viewModel.loadState == .loaded)
        await repository.waitForRequest()
        repository.release()
        let deadline = ContinuousClock.now + .seconds(2)
        while viewModel.videos.count == 1 && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(viewModel.videos == [cached, fresh])
        #expect(viewModel.loadState == .loaded)
    }
    @Test func cacheFillSurvivesCallerCancellationAndUsesOnlyUpcomingClips() async {
        let clips = (0..<3).map { FeedVideo(streamURL: URL(string: "https://example.com/\($0).mp4")!) }
        let cache = MemoryStartupCache([])
        let repository = RecordingFeedRepository(result: .success(FeedPage(items: clips, hasMore: false)))
        let viewModel = VideoFeedViewModel(fetchFeed: FetchFeedUseCase(repository: repository), startupCache: cache)
        await viewModel.loadIfNeeded()
        let viewTask = Task { @MainActor in viewModel.prepareStartupCache(currentIndex: 0) }
        await viewTask.value
        viewTask.cancel()
        viewModel.prepareStartupCache(currentIndex: 1)
        await cache.waitForStore()
        #expect(cache.stored == Array(clips.dropFirst()))
        #expect(cache.storeCount == 1)
    }

    private static func clip(_ n: Int) -> FeedVideo {
        FeedVideo(streamURL: URL(string: "https://example.com/clips/\(n).mp4")!)
    }

    private static func photoPost(_ n: Int) -> FeedVideo {
        let photos = (1...2).map { URL(string: "https://example.com/photos/\(n)/\($0).jpg")! }
        return FeedVideo(streamURL: photos[0], photoURLs: photos)
    }

    /// The cache keeps clip files, and a photo post has none: it is never one of the posts the fill is given.
    @Test func theCacheFillPicksVideoPostsOnly() {
        let c0 = Self.clip(0)
        let p0 = Self.photoPost(0)
        let p1 = Self.photoPost(1)
        let c2 = Self.clip(2)
        let p2 = Self.photoPost(2)
        let c3 = Self.clip(3)
        let c4 = Self.clip(4)

        // The next two video posts after the current one, the photo posts between them skipped.
        #expect(VideoFeedViewModel.startupCacheCandidates(in: [c0, p1, p2, c3, c4], currentIndex: 0) == [c3, c4])
        // Nothing after it: the current post, when it is a video post.
        #expect(VideoFeedViewModel.startupCacheCandidates(in: [c0, p1], currentIndex: 0) == [c0])
        // Nothing after it and it is a photo post itself: nothing to fill with.
        #expect(VideoFeedViewModel.startupCacheCandidates(in: [p0, p1], currentIndex: 0).isEmpty)
        // On a photo post, with a clip after it.
        #expect(VideoFeedViewModel.startupCacheCandidates(in: [c0, p1, c2], currentIndex: 1) == [c2])
    }

    /// The fill itself is handed video posts only, so a photo post does not take one of the cache's two places.
    @Test(.timeLimit(.minutes(1)))
    func theFillOfAFeedWithPhotoPostsIsGivenVideoPostsOnly() async {
        let c0 = Self.clip(0)
        let p1 = Self.photoPost(1)
        let c2 = Self.clip(2)
        let p3 = Self.photoPost(3)
        let c4 = Self.clip(4)
        let cache = MemoryStartupCache([])
        let repository = RecordingFeedRepository(
            result: .success(FeedPage(items: [c0, p1, c2, p3, c4], hasMore: false)))
        let viewModel = VideoFeedViewModel(fetchFeed: FetchFeedUseCase(repository: repository), startupCache: cache)
        await viewModel.loadIfNeeded()

        viewModel.prepareStartupCache(currentIndex: 0)
        await cache.waitForStore()

        #expect(cache.stored == [c2, c4])
        #expect(cache.storeCount == 1)
    }

    /// A page with nothing to fill the cache with does not spend the session's one fill: a later page with a clip still
    /// fills it.
    @Test(.timeLimit(.minutes(1)))
    func aFillWithNothingToStoreDoesNotSpendTheOneFill() async {
        let c0 = Self.clip(0)
        let p1 = Self.photoPost(1)
        let cache = MemoryStartupCache([])
        let repository = RecordingFeedRepository(result: .success(FeedPage(items: [c0, p1], hasMore: false)))
        let viewModel = VideoFeedViewModel(fetchFeed: FetchFeedUseCase(repository: repository), startupCache: cache)
        await viewModel.loadIfNeeded()
        // The last post is a photo post: nothing after it, and nothing of its own to keep.
        #expect(VideoFeedViewModel.startupCacheCandidates(in: [c0, p1], currentIndex: 1).isEmpty)

        viewModel.prepareStartupCache(currentIndex: 1)
        viewModel.prepareStartupCache(currentIndex: 0)
        await cache.waitForStore()

        #expect(cache.stored == [c0])
        #expect(cache.storeCount == 1)
    }

    /// The fill is asked for by the page the viewer is on, which is always inside the feed. An index that is not must
    /// still get an answer, not a crash.
    @Test func theCacheFillCandidatesOfAnIndexOutsideTheFeedAreEmpty() {
        let feed = [Self.clip(0), Self.photoPost(1), Self.clip(2)]

        #expect(VideoFeedViewModel.startupCacheCandidates(in: feed, currentIndex: 3).isEmpty)
        #expect(VideoFeedViewModel.startupCacheCandidates(in: feed, currentIndex: -1).isEmpty)
        #expect(VideoFeedViewModel.startupCacheCandidates(in: [], currentIndex: 0).isEmpty)
    }

    /// The refresh that follows a cached start is the first page of the launch's order, so it carries the seed.
    @Test func theRefreshAfterACachedStartCarriesTheSeed() async throws {
        let cached = FeedVideo(streamURL: URL(string: "https://example.com/cached.mp4")!)
        let repository = RecordingFeedRepository(result: .success(FeedPage(items: [cached], hasMore: false)))
        let viewModel = VideoFeedViewModel(
            fetchFeed: FetchFeedUseCase(repository: repository), startupCache: MemoryStartupCache([cached]),
            seedProvider: { 77 })

        await viewModel.loadIfNeeded()
        let deadline = ContinuousClock.now + .seconds(2)
        while repository.fetchCount == 0 && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }

        #expect(repository.seeds == [77])
    }

    /// The restore of the saved clips is part of the first load: it waits for the launch gate too, so the refresh that
    /// follows it already has the position.
    @Test(.timeLimit(.minutes(1)))
    func theSavedClipsAreNotRestoredBeforeTheGateHasDecided() async throws {
        let cached = FeedVideo(streamURL: URL(string: "https://example.com/cached.mp4")!)
        let repository = RecordingFeedRepository(result: .success(FeedPage(items: [cached], hasMore: false)))
        let hold = PositionHold()
        let viewModel = VideoFeedViewModel(
            fetchFeed: FetchFeedUseCase(repository: repository), startupCache: MemoryStartupCache([cached]),
            launchPosition: { await hold.wait() })

        let load = Task { await viewModel.loadIfNeeded() }
        try await Task.sleep(for: .milliseconds(30))
        #expect(viewModel.videos.isEmpty)
        #expect(viewModel.restoredStartupCache == false)

        hold.release(ViewerPosition(latitude: 13.76, longitude: 100.5))
        await load.value

        #expect(viewModel.videos.first?.id == cached.id)
        #expect(viewModel.restoredStartupCache == true)
    }

    /// The refresh that follows a cached start is a request of the launch like any other: it carries the position.
    @Test func theRefreshAfterACachedStartCarriesThePosition() async throws {
        let cached = FeedVideo(streamURL: URL(string: "https://example.com/cached.mp4")!)
        let repository = RecordingFeedRepository(result: .success(FeedPage(items: [cached], hasMore: false)))
        let position = ViewerPosition(latitude: 13.76, longitude: 100.5)
        let viewModel = VideoFeedViewModel(
            fetchFeed: FetchFeedUseCase(repository: repository), startupCache: MemoryStartupCache([cached]),
            seedProvider: { 77 }, launchPosition: { position })

        await viewModel.loadIfNeeded()
        let deadline = ContinuousClock.now + .seconds(2)
        while repository.fetchCount == 0 && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }

        #expect(repository.positions == [position])
    }
}
