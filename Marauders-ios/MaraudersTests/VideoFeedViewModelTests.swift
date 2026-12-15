//
//  VideoFeedViewModelTests.swift
//  MaraudersTests
//

import Foundation
import Observation
import Testing

@testable import Marauders

/// Where a test keeps the task that the session change started.
@MainActor
private final class RestartHandle {
    var task: Task<Void, Never>?
}

/// Runs `change` from inside the next write to `property` of `viewModel`, the way SwiftUI runs `ContentView`'s
/// `onChange(of: isSignedIn)`: on 2026-12-01 the handler arrived through `UpdateGroup.end` and
/// `ObservationRegistrar.withMutation`, from inside the write of `loadState` in `reload()`, and the feed turned its
/// spinner for good.
@MainActor
private func deliverInsideNextWrite<Value>(
    to property: KeyPath<VideoFeedViewModel, Value>, of viewModel: VideoFeedViewModel,
    _ change: @escaping @MainActor () -> Void
) {
    withObservationTracking {
        _ = viewModel[keyPath: property]
    } onChange: {
        MainActor.assumeIsolated { change() }
    }
}

private struct MockFeedRepository: FeedRepository {
    var result: Result<FeedPage, Error>

    func fetchFeed(limit: Int, cursor: UUID?) async throws -> FeedPage {
        try result.get()
    }
}

/// A startup cache that holds the clips a test saved in it, and remembers each file it was told to forget.
private final class SavedClipsCache: FeedStartupCaching, FeedMediaCaching, @unchecked Sendable {
    private let saved: [FeedVideo]
    private(set) var invalidated: [URL] = []

    init(saved: [FeedVideo] = []) { self.saved = saved }

    func cachedVideos() async -> [FeedVideo] { saved }
    func store(_ videos: [FeedVideo]) async {}
    func localURL(for remote: URL) async -> URL? { nil }
    func invalidate(_ remote: URL) async { invalidated.append(remote) }
}

@MainActor
struct VideoFeedViewModelTests {
    @Test func concurrentInitialLoadsShareOneRequest() async {
        // A class, not an actor: Swift 6.4 does not let an actor conform to this MainActor-isolated protocol.
        final class CountingRepository: FeedRepository, @unchecked Sendable {
            var calls = 0
            let page: FeedPage

            init(page: FeedPage) { self.page = page }

            func fetchFeed(limit: Int, cursor: UUID?) async throws -> FeedPage {
                calls += 1
                await Task.yield()
                return page
            }
        }
        let clip = FeedVideo(streamURL: URL(string: "https://example.com/first.mp4")!)
        let repository = CountingRepository(page: FeedPage(items: [clip], hasMore: false))
        let viewModel = VideoFeedViewModel(fetchFeed: FetchFeedUseCase(repository: repository))
        let callers = (0..<20).map { _ in
            Task { @MainActor in
                await viewModel.loadIfNeeded()
                #expect(viewModel.loadState == .loaded)
                #expect(viewModel.videos.count == 1)
            }
        }
        for caller in callers { await caller.value }
        await viewModel.awaitInitialLoad()
        #expect(repository.calls == 1)
    }

    @Test func reloadEmptyPersonalFeedIsValidEmptyState() async {
        let repo = MockFeedRepository(result: .success(FeedPage(items: [], hasMore: false)))
        let viewModel = VideoFeedViewModel(fetchFeed: FetchFeedUseCase(repository: repo))

        await viewModel.reload()

        #expect(viewModel.videos.isEmpty)
        #expect(viewModel.loadState == .loaded)
    }

    @Test func replaceAuthorNameUpdatesOnlyMatchingClips() async {
        let mine = FeedVideo(
            streamURL: URL(string: "https://example.com/mine.mp4")!,
            authorName: "@old"
        )
        let other = FeedVideo(
            streamURL: URL(string: "https://example.com/other.mp4")!,
            authorName: "@other"
        )
        let repo = MockFeedRepository(
            result: .success(FeedPage(items: [mine, other], hasMore: false))
        )
        let viewModel = VideoFeedViewModel(fetchFeed: FetchFeedUseCase(repository: repo))
        await viewModel.reload()

        viewModel.replaceAuthorName(from: "@old", to: "@new")

        #expect(viewModel.videos[0].authorName == "@new")
        #expect(viewModel.videos[0].id == mine.id)
        #expect(viewModel.videos[1].authorName == "@other")
    }

    /// The viewer's own clips are in the feed, so renaming or changing the avatar must not cost them their
    /// audio advisory (music-only clips keep their original sound, a declared language stays declared).
    @Test func renameAndAvatarChangeKeepTheAudioAdvisory() async {
        let advisory = ClipAudioAssessment(content: .music, signal: .detected)
        let mine = FeedVideo(
            streamURL: URL(string: "https://example.com/mine.mp4")!, authorName: "@old", audioAssessment: advisory)
        let repo = MockFeedRepository(result: .success(FeedPage(items: [mine], hasMore: false)))
        let viewModel = VideoFeedViewModel(fetchFeed: FetchFeedUseCase(repository: repo))
        await viewModel.reload()

        viewModel.replaceAuthorName(from: "@old", to: "@new")
        #expect(viewModel.videos[0].authorName == "@new")
        #expect(viewModel.videos[0].audioAssessment == advisory)
        #expect(!viewModel.videos[0].allowsAIAudio)

        viewModel.applyAuthorAvatar(url: URL(string: "https://example.com/a.jpg"), for: "@new")
        #expect(viewModel.videos[0].authorAvatarURL == URL(string: "https://example.com/a.jpg"))
        #expect(viewModel.videos[0].audioAssessment == advisory)
    }

    /// Renaming rebuilds the viewer's own posts: a photo post must stay one, or the feed would load its first photo as a clip.
    @Test func renameAndAvatarChangeKeepThePhotos() async {
        let photos = [
            URL(string: "https://example.com/photos/a/01.jpg")!,
            URL(string: "https://example.com/photos/a/02.jpg")!,
        ]
        let mine = FeedVideo(streamURL: photos[0], authorName: "@old", photoURLs: photos)
        let repo = MockFeedRepository(result: .success(FeedPage(items: [mine], hasMore: false)))
        let viewModel = VideoFeedViewModel(fetchFeed: FetchFeedUseCase(repository: repo))
        await viewModel.reload()

        viewModel.replaceAuthorName(from: "@old", to: "@new")
        #expect(viewModel.videos[0].authorName == "@new")
        #expect(viewModel.videos[0].photoURLs == photos)
        #expect(viewModel.videos[0].isPhotoPost)
        #expect(viewModel.videos[0].streamURL == photos[0])
        #expect(viewModel.videos[0].id == mine.id)

        viewModel.applyAuthorAvatar(url: URL(string: "https://example.com/a.jpg"), for: "@new")
        #expect(viewModel.videos[0].authorAvatarURL == URL(string: "https://example.com/a.jpg"))
        #expect(viewModel.videos[0].photoURLs == photos)
        #expect(viewModel.videos[0].isPhotoPost)
        #expect(viewModel.videos[0].streamURL == photos[0])
        #expect(viewModel.videos[0].id == mine.id)
    }

    /// Renaming rebuilds the viewer's clips: they must stay the viewer's own, or the avatar would offer to follow them.
    @Test func renameAndAvatarChangeKeepWhatTheAuthorIsToTheViewer() async {
        let mine = FeedVideo(
            streamURL: URL(string: "https://example.com/mine.mp4")!, authorName: "@old",
            likeCount: 2, likedByViewer: true, commentCount: 1, postedByViewer: true, authorFollowedByViewer: false
        )
        let repo = MockFeedRepository(result: .success(FeedPage(items: [mine], hasMore: false)))
        let viewModel = VideoFeedViewModel(fetchFeed: FetchFeedUseCase(repository: repo))
        await viewModel.reload()

        viewModel.replaceAuthorName(from: "@old", to: "@new")
        viewModel.applyAuthorAvatar(url: URL(string: "https://example.com/a.jpg"), for: "@new")

        let clip = viewModel.videos[0]
        #expect(clip.postedByViewer == true)
        #expect(clip.authorFollowedByViewer == false)
        #expect(clip.likeCount == 2 && clip.likedByViewer == true && clip.commentCount == 1)
    }

    @Test func removeClipTakesItOutOfTheFeedTheMapAndAPendingFocus() async {
        let mine = FeedVideo(
            streamURL: URL(string: "https://example.com/mine.mp4")!, latitude: 1, longitude: 2, authorName: "@me")
        let other = FeedVideo(
            streamURL: URL(string: "https://example.com/other.mp4")!, latitude: 3, longitude: 4, authorName: "@other")
        let repo = MockFeedRepository(result: .success(FeedPage(items: [mine, other], hasMore: false)))
        let viewModel = VideoFeedViewModel(fetchFeed: FetchFeedUseCase(repository: repo))
        await viewModel.reload()
        await viewModel.loadMapClips(country: nil)
        viewModel.requestFocus(on: mine.id)

        await viewModel.removeClip(id: mine.id)

        #expect(viewModel.videos.map(\.id) == [other.id])
        #expect(viewModel.mapFilteredClips.map(\.id) == [other.id])
        #expect(viewModel.focusVideoID == nil)

        await viewModel.removeClip(id: UUID())
        #expect(viewModel.videos.map(\.id) == [other.id])
    }

    @Test func removeClipAlsoForgetsItsFileInTheStartupCache() async {
        final class RecordingCache: FeedStartupCaching, FeedMediaCaching, @unchecked Sendable {
            private(set) var invalidated: [URL] = []
            func cachedVideos() async -> [FeedVideo] { [] }
            func store(_ videos: [FeedVideo]) async {}
            func localURL(for remote: URL) async -> URL? { nil }
            func invalidate(_ remote: URL) async { invalidated.append(remote) }
        }
        let mine = FeedVideo(streamURL: URL(string: "https://example.com/mine.mp4")!)
        let repo = MockFeedRepository(result: .success(FeedPage(items: [mine], hasMore: false)))
        let cache = RecordingCache()
        let viewModel = VideoFeedViewModel(fetchFeed: FetchFeedUseCase(repository: repo), startupCache: cache)
        await viewModel.reload()

        await viewModel.removeClip(id: mine.id)

        #expect(cache.invalidated == [mine.streamURL])
        #expect(viewModel.videos.isEmpty)
    }

    @Test func replaceAuthorNameIgnoresEmptyOrSameValue() async {
        let mine = FeedVideo(
            streamURL: URL(string: "https://example.com/mine.mp4")!,
            authorName: "@old"
        )
        let repo = MockFeedRepository(
            result: .success(FeedPage(items: [mine], hasMore: false))
        )
        let viewModel = VideoFeedViewModel(fetchFeed: FetchFeedUseCase(repository: repo))
        await viewModel.reload()

        viewModel.replaceAuthorName(from: "", to: "@new")
        viewModel.replaceAuthorName(from: "@old", to: "@old")

        #expect(viewModel.videos[0].authorName == "@old")
    }

    @Test func applyAuthorAvatarUpdatesOnlyMatchingClips() async {
        let mine = FeedVideo(
            streamURL: URL(string: "https://example.com/mine.mp4")!,
            authorName: "@me"
        )
        let other = FeedVideo(
            streamURL: URL(string: "https://example.com/other.mp4")!,
            authorName: "@other"
        )
        let repo = MockFeedRepository(
            result: .success(FeedPage(items: [mine, other], hasMore: false))
        )
        let viewModel = VideoFeedViewModel(fetchFeed: FetchFeedUseCase(repository: repo))
        await viewModel.reload()

        let url = URL(string: "https://cdn.example.com/a.jpg")!
        viewModel.applyAuthorAvatar(url: url, for: "@me")

        #expect(viewModel.videos[0].authorAvatarURL == url)
        #expect(viewModel.videos[1].authorAvatarURL == nil)
    }

    @Test func applyAuthorAvatarIgnoresEmptyHandle() async {
        let mine = FeedVideo(
            streamURL: URL(string: "https://example.com/mine.mp4")!,
            authorName: "@me"
        )
        let repo = MockFeedRepository(
            result: .success(FeedPage(items: [mine], hasMore: false))
        )
        let viewModel = VideoFeedViewModel(fetchFeed: FetchFeedUseCase(repository: repo))
        await viewModel.reload()

        viewModel.applyAuthorAvatar(url: URL(string: "https://cdn.example.com/a.jpg")!, for: "")

        #expect(viewModel.videos[0].authorAvatarURL == nil)
    }

    @Test func staleReloadResponseIsIgnored() async {
        final class DelayedRepository: FeedRepository, @unchecked Sendable {
            private var firstContinuation: CheckedContinuation<FeedPage, Error>?
            private var firstRequestSignal: CheckedContinuation<Void, Never>?

            func fetchFeed(limit: Int, cursor: UUID?) async throws -> FeedPage {
                if let continuation = firstContinuation {
                    return FeedPage(
                        items: [
                            FeedVideo(
                                streamURL: URL(string: "https://example.com/new.mp4")!
                            )
                        ],
                        hasMore: false
                    )
                }
                return try await withCheckedThrowingContinuation { continuation in
                    firstContinuation = continuation
                    firstRequestSignal?.resume()
                    firstRequestSignal = nil
                }
            }

            func waitForFirstRequest() async {
                if firstContinuation != nil { return }
                await withCheckedContinuation { continuation in
                    firstRequestSignal = continuation
                }
            }

            func completeFirst(with page: FeedPage) {
                firstContinuation?.resume(returning: page)
                firstContinuation = nil
            }
        }

        let repo = DelayedRepository()
        let viewModel = VideoFeedViewModel(fetchFeed: FetchFeedUseCase(repository: repo))

        async let first: Void = viewModel.reload()
        await repo.waitForFirstRequest()
        async let second: Void = viewModel.reload()
        await second
        repo.completeFirst(
            with: FeedPage(
                items: [FeedVideo(streamURL: URL(string: "https://example.com/stale.mp4")!)],
                hasMore: false
            )
        )
        await first

        #expect(viewModel.videos.first?.streamURL.absoluteString.contains("new.mp4") == true)
        #expect(viewModel.videos.first?.streamURL.absoluteString.contains("stale.mp4") == false)
    }

    @Test func loadMoreAppendsNextPage() async {
        let id1 = UUID(uuidString: "11111111-1111-1111-1111-111111111111")!
        let id2 = UUID(uuidString: "22222222-2222-2222-2222-222222222222")!

        final class PagingRepository: FeedRepository, @unchecked Sendable {
            let firstID: UUID
            let secondID: UUID

            init(firstID: UUID, secondID: UUID) {
                self.firstID = firstID
                self.secondID = secondID
            }

            func fetchFeed(limit: Int, cursor: UUID?) async throws -> FeedPage {
                if cursor == nil {
                    return FeedPage(
                        items: [
                            FeedVideo(
                                id: firstID,
                                streamURL: URL(string: "https://example.com/1.mp4")!
                            )
                        ],
                        hasMore: true
                    )
                }
                #expect(cursor == firstID)
                return FeedPage(
                    items: [
                        FeedVideo(
                            id: secondID,
                            streamURL: URL(string: "https://example.com/2.mp4")!
                        )
                    ],
                    hasMore: false
                )
            }
        }

        let viewModel = VideoFeedViewModel(
            fetchFeed: FetchFeedUseCase(
                repository: PagingRepository(firstID: id1, secondID: id2),
                defaultLimit: 1
            )
        )
        await viewModel.reload()
        #expect(viewModel.videos.count == 1)

        await viewModel.loadMoreIfNearEnd(currentIndex: 0)
        #expect(viewModel.videos.count == 2)
        #expect(viewModel.videos.last?.id == id2)
    }

    @Test func ensureVideoLoadedPaginatesPastFirstPage() async {
        let id1 = UUID(uuidString: "11111111-1111-1111-1111-111111111111")!
        let targetID = UUID(uuidString: "22222222-2222-2222-2222-222222222222")!

        final class DeepClipRepository: FeedRepository, @unchecked Sendable {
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
                        FeedVideo(id: targetID, streamURL: URL(string: "https://example.com/2.mp4")!)
                    ],
                    hasMore: false
                )
            }
        }

        let viewModel = VideoFeedViewModel(
            fetchFeed: FetchFeedUseCase(
                repository: DeepClipRepository(firstID: id1, targetID: targetID),
                defaultLimit: 1
            )
        )
        await viewModel.reload()
        #expect(viewModel.videos.count == 1)

        let found = await viewModel.ensureVideoLoaded(videoID: targetID)
        #expect(found)
        #expect(viewModel.videos.contains(where: { $0.id == targetID }))
    }

    @Test func syncHeadPrependsNewClipWithoutDroppingTail() async {
        let id1 = UUID(uuidString: "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa")!
        let id2 = UUID(uuidString: "cccccccc-cccc-cccc-cccc-cccccccccccc")!
        let newID = UUID(uuidString: "bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb")!

        final class HeadRepository: FeedRepository, @unchecked Sendable {
            let id1: UUID
            let id2: UUID
            let newID: UUID
            var callCount = 0

            init(id1: UUID, id2: UUID, newID: UUID) {
                self.id1 = id1
                self.id2 = id2
                self.newID = newID
            }

            func fetchFeed(limit: Int, cursor: UUID?) async throws -> FeedPage {
                callCount += 1
                switch callCount {
                case 1:
                    return FeedPage(
                        items: [
                            FeedVideo(id: self.id1, streamURL: URL(string: "https://example.com/1.mp4")!)
                        ],
                        hasMore: true
                    )
                case 2:
                    return FeedPage(
                        items: [
                            FeedVideo(id: self.id2, streamURL: URL(string: "https://example.com/2.mp4")!)
                        ],
                        hasMore: false
                    )
                default:
                    return FeedPage(
                        items: [
                            FeedVideo(
                                id: self.newID,
                                streamURL: URL(string: "https://example.com/new.mp4")!,
                                latitude: 1,
                                longitude: 2
                            ),
                            FeedVideo(id: self.id1, streamURL: URL(string: "https://example.com/1.mp4")!),
                        ],
                        hasMore: false
                    )
                }
            }
        }

        let repo = HeadRepository(id1: id1, id2: id2, newID: newID)
        let viewModel = VideoFeedViewModel(fetchFeed: FetchFeedUseCase(repository: repo, defaultLimit: 1))

        await viewModel.reload()
        await viewModel.loadMoreIfNearEnd(currentIndex: 0)
        #expect(viewModel.videos.count == 2)

        await viewModel.syncHeadWithServer()
        #expect(viewModel.videos.first?.id == newID)
        #expect(viewModel.videos.count == 3)
        #expect(viewModel.videosWithMapCoordinates.count == 1)
    }

    @Test func loadMapClipsKeepsOnlyClipsWithCoordinates() async {
        let withCoordinate = FeedVideo(
            streamURL: URL(string: "https://example.com/a.mp4")!,
            latitude: 13.7,
            longitude: 100.5,
            country: "TH"
        )
        let withoutCoordinate = FeedVideo(
            streamURL: URL(string: "https://example.com/b.mp4")!,
            country: "TH"
        )
        let repo = MockFeedRepository(
            result: .success(FeedPage(items: [withCoordinate, withoutCoordinate], hasMore: false))
        )
        let viewModel = VideoFeedViewModel(fetchFeed: FetchFeedUseCase(repository: repo))

        await viewModel.loadMapClips(country: "TH")

        #expect(viewModel.mapFilteredClips.map(\.id) == [withCoordinate.id])
    }

    @Test func loadMapClipsForwardsCountryAndLoadsAllWhenNil() async {
        let clip = FeedVideo(
            streamURL: URL(string: "https://example.com/a.mp4")!,
            latitude: 1,
            longitude: 2,
            country: "TH"
        )
        let repo = RecordingFeedRepository(
            result: .success(FeedPage(items: [clip], hasMore: false))
        )
        let viewModel = VideoFeedViewModel(fetchFeed: FetchFeedUseCase(repository: repo))

        await viewModel.loadMapClips(country: "TH")
        #expect(repo.lastCountry == "TH")
        #expect(viewModel.mapFilteredClips.count == 1)

        await viewModel.loadMapClips(country: nil)
        #expect(repo.lastCountry == nil)
        #expect(viewModel.mapFilteredClips.count == 1)
    }

    // MARK: - Taking a reported or blocked person's clips off the screen

    /// A clip of `author` (nil: a clip with no author on record) that the map can pin.
    private func clip(_ name: String, by author: String?) -> FeedVideo {
        FeedVideo(
            streamURL: URL(string: "https://example.com/\(name).mp4")!, latitude: 1, longitude: 2, authorName: author)
    }

    @Test func removeClipsByAuthorTakesEveryClipOfThatPersonOutOfTheFeedTheMapAndAPendingFocus() async {
        let first = clip("a1", by: "@alice")
        let bobs = clip("b1", by: "@bob")
        let second = clip("a2", by: "@alice")
        let carols = clip("c1", by: "@carol")
        let repo = MockFeedRepository(result: .success(FeedPage(items: [first, bobs, second, carols], hasMore: false)))
        let viewModel = VideoFeedViewModel(fetchFeed: FetchFeedUseCase(repository: repo))
        await viewModel.reload()
        await viewModel.loadMapClips(country: nil)
        viewModel.requestFocus(on: second.id)

        await viewModel.removeClips(byAuthor: "@alice")

        #expect(viewModel.videos.map(\.id) == [bobs.id, carols.id])
        #expect(viewModel.mapFilteredClips.map(\.id) == [bobs.id, carols.id])
        #expect(viewModel.focusVideoID == nil)
    }

    @Test func aPendingFocusOnSomeoneElsesClipSurvivesRemovingAnAuthor() async {
        let alices = clip("a1", by: "@alice")
        let bobs = clip("b1", by: "@bob")
        let repo = MockFeedRepository(result: .success(FeedPage(items: [alices, bobs], hasMore: false)))
        let viewModel = VideoFeedViewModel(fetchFeed: FetchFeedUseCase(repository: repo))
        await viewModel.reload()
        viewModel.requestFocus(on: bobs.id)

        await viewModel.removeClips(byAuthor: "@alice")

        #expect(viewModel.focusVideoID == bobs.id)
        #expect(viewModel.videos.map(\.id) == [bobs.id])
    }

    /// The Worker stores a handle with its `@` and in lowercase; the one a block or a report carries is the one the
    /// screen had, in whatever spelling, and a clip's author may be spelled either way too.
    @Test(arguments: [("@alice", "@Alice"), ("@Alice", "@alice"), ("@alice", "alice"), ("@alice", " @ALICE ")])
    func removeClipsByAuthorReadsHandlesTheWayTheWorkerStoresThem(authorName: String, handle: String) async {
        let theirs = clip("a1", by: authorName)
        let others = clip("b1", by: "@bob")
        let repo = MockFeedRepository(result: .success(FeedPage(items: [theirs, others], hasMore: false)))
        let viewModel = VideoFeedViewModel(fetchFeed: FetchFeedUseCase(repository: repo))
        await viewModel.reload()
        await viewModel.loadMapClips(country: nil)

        await viewModel.removeClips(byAuthor: handle)

        #expect(viewModel.videos.map(\.id) == [others.id])
        #expect(viewModel.mapFilteredClips.map(\.id) == [others.id])
    }

    /// Review Focus 3: the clip on screen is the one blocked, whether it is the first, a middle or the last.
    @Test(arguments: [0, 1, 2])
    func removingTheFirstAMiddleOrTheLastOfThreeClipsByAuthorLeavesTheOtherTwoInOrder(position: Int) async {
        let others = [clip("b1", by: "@bob"), clip("c1", by: "@carol")]
        var clips = others
        clips.insert(clip("a1", by: "@alice"), at: position)
        let repo = MockFeedRepository(result: .success(FeedPage(items: clips, hasMore: false)))
        let viewModel = VideoFeedViewModel(fetchFeed: FetchFeedUseCase(repository: repo))
        await viewModel.reload()
        await viewModel.loadMapClips(country: nil)

        await viewModel.removeClips(byAuthor: "@alice")

        #expect(viewModel.videos.map(\.id) == others.map(\.id))
        #expect(viewModel.mapFilteredClips.map(\.id) == others.map(\.id))
        #expect(viewModel.loadState == .loaded)
    }

    /// Review Focus 3, for a report of one clip.
    @Test(arguments: [0, 1, 2])
    func removingTheFirstAMiddleOrTheLastOfThreeClipsByIDLeavesTheOtherTwoInOrder(position: Int) async {
        let others = [clip("b1", by: "@bob"), clip("c1", by: "@carol")]
        let reported = clip("a1", by: "@alice")
        var clips = others
        clips.insert(reported, at: position)
        let repo = MockFeedRepository(result: .success(FeedPage(items: clips, hasMore: false)))
        let viewModel = VideoFeedViewModel(fetchFeed: FetchFeedUseCase(repository: repo))
        await viewModel.reload()
        await viewModel.loadMapClips(country: nil)

        await viewModel.removeClip(id: reported.id)

        #expect(viewModel.videos.map(\.id) == others.map(\.id))
        #expect(viewModel.mapFilteredClips.map(\.id) == others.map(\.id))
        #expect(viewModel.loadState == .loaded)
    }

    /// Review Focus 3, the only clip: the feed is loaded and has nothing, which is the state that shows "No clips to show yet".
    @Test(arguments: [false, true])
    func removingTheOnlyClipLeavesTheFeedLoadedAndEmpty(byAuthor: Bool) async {
        let only = clip("a1", by: "@alice")
        let repo = MockFeedRepository(result: .success(FeedPage(items: [only], hasMore: false)))
        let viewModel = VideoFeedViewModel(fetchFeed: FetchFeedUseCase(repository: repo))
        await viewModel.reload()
        await viewModel.loadMapClips(country: nil)

        if byAuthor {
            await viewModel.removeClips(byAuthor: "@alice")
        } else {
            await viewModel.removeClip(id: only.id)
        }

        #expect(viewModel.videos.isEmpty)
        #expect(viewModel.mapFilteredClips.isEmpty)
        #expect(viewModel.loadState == .loaded)
    }

    /// Review Focus 3, the saved copy: the files forgotten are the person's clips on the feed, on the map and in the saved
    /// copy, which keeps a clip the fresh page no longer lists. Nobody else's, and each file once.
    @Test func removeClipsByAuthorForgetsTheFilesOfTheirListedMappedAndSavedClipsAndNoOthers() async {
        let listedAndSaved = clip("a1", by: "@alice")
        let others = clip("b1", by: "@bob")
        let listedSpelledAnotherWay = clip("a2", by: "@Alice")
        let mapOnly = clip("a3", by: "@alice")
        let savedOnly = clip("a4", by: "@alice")
        let savedOfSomeoneElse = clip("b2", by: "@bob")
        let repo = RecordingFeedRepository(
            result: .success(FeedPage(items: [listedAndSaved, others, listedSpelledAnotherWay], hasMore: false)))
        repo.resultForCountry["TH"] = .success(FeedPage(items: [mapOnly, others], hasMore: false))
        let cache = SavedClipsCache(saved: [listedAndSaved, savedOnly, savedOfSomeoneElse])
        let viewModel = VideoFeedViewModel(fetchFeed: FetchFeedUseCase(repository: repo), startupCache: cache)
        await viewModel.reload()
        await viewModel.loadMapClips(country: "TH")

        await viewModel.removeClips(byAuthor: "@alice")

        let theirFiles = [listedAndSaved, listedSpelledAnotherWay, mapOnly, savedOnly].map(\.streamURL)
        #expect(Set(cache.invalidated) == Set(theirFiles))
        #expect(cache.invalidated.count == theirFiles.count, "a file is forgotten once, though two lists hold its clip")
        #expect(viewModel.videos.map(\.id) == [others.id])
        #expect(viewModel.mapFilteredClips.map(\.id) == [others.id])
    }

    /// A clip reported from a profile grid is on neither list, but the saved copy may still hold it: its file goes too, or
    /// the clip would be the first one of the next cold start. Nobody else's file goes.
    @Test func removeClipAlsoForgetsASavedCopyThatNeitherListHolds() async {
        let reported = clip("a1", by: "@alice")
        let listed = clip("b1", by: "@bob")
        let savedOfSomeoneElse = clip("c1", by: "@carol")
        let repo = MockFeedRepository(result: .success(FeedPage(items: [listed], hasMore: false)))
        let cache = SavedClipsCache(saved: [reported, savedOfSomeoneElse])
        let viewModel = VideoFeedViewModel(fetchFeed: FetchFeedUseCase(repository: repo), startupCache: cache)
        await viewModel.reload()

        await viewModel.removeClip(id: reported.id)

        #expect(cache.invalidated == [reported.streamURL])
        #expect(viewModel.videos.map(\.id) == [listed.id])
    }

    /// The clip is often on the feed, on the map and in the saved copy at once: its file goes once.
    @Test func removeClipForgetsAFileOnceThoughTheFeedTheMapAndTheSavedCopyAllHoldTheClip() async {
        let reported = clip("a1", by: "@alice")
        let repo = MockFeedRepository(result: .success(FeedPage(items: [reported], hasMore: false)))
        let cache = SavedClipsCache(saved: [reported])
        let viewModel = VideoFeedViewModel(fetchFeed: FetchFeedUseCase(repository: repo), startupCache: cache)
        await viewModel.reload()
        await viewModel.loadMapClips(country: nil)

        await viewModel.removeClip(id: reported.id)

        #expect(cache.invalidated == [reported.streamURL])
        #expect(viewModel.videos.isEmpty)
        #expect(viewModel.mapFilteredClips.isEmpty)
    }

    // MARK: - A clip taken off the feed under the comments that were open on it

    /// The comments sheet of a clip closes when a report, a block or a delete takes the clip off the feed in the session
    /// the sheet was opened under: the view asks this as the feed's clips change.
    @Test func aClipTakenOffTheFeedHasLeftItForTheSessionTheCommentsOpenedUnder() async {
        let reported = clip("a1", by: "@alice")
        let others = clip("b1", by: "@bob")
        let theirs = clip("a2", by: "@alice")
        let repo = MockFeedRepository(result: .success(FeedPage(items: [reported, others, theirs], hasMore: false)))
        let viewModel = VideoFeedViewModel(fetchFeed: FetchFeedUseCase(repository: repo))
        await viewModel.reload()
        let session = viewModel.sessionGeneration
        #expect(!viewModel.clipLeftTheFeed(reported.id, sinceSession: session), "still listed")

        await viewModel.removeClip(id: reported.id)
        #expect(viewModel.clipLeftTheFeed(reported.id, sinceSession: session), "reported")
        #expect(!viewModel.clipLeftTheFeed(others.id, sinceSession: session), "another clip's comments stay")

        await viewModel.removeClips(byAuthor: "@alice")
        #expect(viewModel.clipLeftTheFeed(theirs.id, sinceSession: session), "its owner was blocked")
        #expect(!viewModel.clipLeftTheFeed(others.id, sinceSession: session))
    }

    /// A session that ends empties the feed too, and a guest keeps reading the comments of the clip they were on: that is
    /// no clip taken off.
    @Test func aSessionChangeEmptiesTheFeedButTakesNoClipOffForTheSheetOpenedBefore() async {
        let reading = clip("a1", by: "@alice")
        let repo = MockFeedRepository(result: .success(FeedPage(items: [reading], hasMore: false)))
        let viewModel = VideoFeedViewModel(fetchFeed: FetchFeedUseCase(repository: repo))
        await viewModel.reload()
        let session = viewModel.sessionGeneration

        viewModel.resetForSessionChange()

        #expect(viewModel.videos.isEmpty)
        #expect(!viewModel.clipLeftTheFeed(reading.id, sinceSession: session))
    }

    @Test func removeClipsByAuthorWithNoClipOnScreenLeavesTheFeedAndTheCacheAlone() async {
        let bobs = clip("b1", by: "@bob")
        let noAuthor = clip("x1", by: nil)
        let cache = SavedClipsCache(saved: [bobs, noAuthor])
        let repo = MockFeedRepository(result: .success(FeedPage(items: [bobs, noAuthor], hasMore: false)))
        let viewModel = VideoFeedViewModel(fetchFeed: FetchFeedUseCase(repository: repo), startupCache: cache)
        await viewModel.reload()
        await viewModel.loadMapClips(country: nil)
        viewModel.requestFocus(on: bobs.id)

        await viewModel.removeClips(byAuthor: "@alice")

        #expect(viewModel.videos.map(\.id) == [bobs.id, noAuthor.id])
        #expect(viewModel.mapFilteredClips.map(\.id) == [bobs.id, noAuthor.id])
        #expect(viewModel.focusVideoID == bobs.id)
        #expect(cache.invalidated.isEmpty)
    }

    // MARK: - A session change that SwiftUI delivers from inside a write to the model

    /// `ContentView` used to reset the feed at once and load again in a task. Delivered from inside `reload()`'s write
    /// of `loadState`, that reset cancelled the reload, the write then landed after it and left `.loading` behind, and
    /// `loadIfNeeded` kept waiting for a load that never came: the spinner never stopped.
    @Test func aSessionChangeDeliveredInsideTheLoadStateWriteStillEndsWithTheFeedLoaded() async {
        let first = clip("a1", by: "@alice")
        let repo = MockFeedRepository(result: .success(FeedPage(items: [first], hasMore: false)))
        let viewModel = VideoFeedViewModel(fetchFeed: FetchFeedUseCase(repository: repo))
        let restart = RestartHandle()
        deliverInsideNextWrite(to: \.loadState, of: viewModel) {
            restart.task = viewModel.restartForSessionChange()
        }

        await viewModel.loadIfNeeded()
        await restart.task?.value

        #expect(restart.task != nil, "the session change reached the model")
        #expect(viewModel.loadState == .loaded)
        #expect(viewModel.videos.map(\.id) == [first.id])
    }

    /// The same delivery inside the restore of a cached clip (the write of `videos`) dropped the refresh that was
    /// already on its way, so the feed kept the one cached clip and nothing after it.
    @Test func aSessionChangeDeliveredInsideTheRestoreOfACachedClipStillMergesTheFreshFeed() async throws {
        let cached = clip("c1", by: "@alice")
        let fresh = clip("f1", by: "@bob")
        let repo = MockFeedRepository(result: .success(FeedPage(items: [cached, fresh], hasMore: false)))
        let viewModel = VideoFeedViewModel(
            fetchFeed: FetchFeedUseCase(repository: repo), startupCache: SavedClipsCache(saved: [cached]))
        let restart = RestartHandle()
        deliverInsideNextWrite(to: \.videos, of: viewModel) {
            restart.task = viewModel.restartForSessionChange()
        }

        await viewModel.loadIfNeeded()
        await restart.task?.value
        let deadline = ContinuousClock.now + .seconds(2)
        while viewModel.videos.count < 2 && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }

        #expect(restart.task != nil, "the session change reached the model")
        #expect(viewModel.videos.map(\.id) == [cached.id, fresh.id])
        #expect(viewModel.loadState == .loaded)
    }

    // MARK: The seed of the launch

    /// Every page of a launch is cut from one order, so every feed request of it asks with the same seed.
    @Test func everyFeedRequestOfALaunchCarriesTheSameSeed() async {
        let clip = FeedVideo(streamURL: URL(string: "https://example.com/a.mp4")!)
        let repository = RecordingFeedRepository(result: .success(FeedPage(items: [clip], hasMore: true)))
        let viewModel = VideoFeedViewModel(fetchFeed: FetchFeedUseCase(repository: repository), seedProvider: { 1234 })

        await viewModel.reload()
        await viewModel.loadMoreIfNearEnd(currentIndex: 0)
        await viewModel.syncHeadWithServer()
        await viewModel.reload()

        #expect(repository.seeds == [1234, 1234, 1234, 1234])
    }

    /// A new launch, and signing in or out (another viewer, another follows), start a new order; pulling to refresh
    /// within one launch keeps the one it has.
    @Test func aSessionChangeDrawsANewSeedAndAReloadKeepsIt() async {
        var drawn: [UInt32] = [1, 2, 3]
        let repository = RecordingFeedRepository(result: .success(FeedPage(items: [], hasMore: false)))
        let viewModel = VideoFeedViewModel(
            fetchFeed: FetchFeedUseCase(repository: repository), seedProvider: { drawn.removeFirst() })

        await viewModel.reload()
        await viewModel.reload()
        viewModel.resetForSessionChange()
        await viewModel.reload()

        #expect(repository.seeds == [1, 1, 2])
    }

    /// The map's pins stay newest first: asking for them sends no seed.
    @Test func theMapPinsAreAskedForWithoutASeed() async {
        let repository = RecordingFeedRepository(result: .success(FeedPage(items: [], hasMore: false)))
        let viewModel = VideoFeedViewModel(fetchFeed: FetchFeedUseCase(repository: repository), seedProvider: { 9 })

        await viewModel.loadMapClips(country: nil)

        #expect(repository.seeds == [nil])
    }

    // MARK: The position of the launch

    /// The first load waits for the launch gate and sends what it answers.
    @Test(.timeLimit(.minutes(1)))
    func theFirstLoadWaitsForTheLaunchPositionAndSendsIt() async throws {
        let clip = FeedVideo(streamURL: URL(string: "https://example.com/a.mp4")!)
        let repository = RecordingFeedRepository(result: .success(FeedPage(items: [clip], hasMore: false)))
        let position = ViewerPosition(latitude: 13.76, longitude: 100.5)
        let hold = PositionHold()
        let viewModel = VideoFeedViewModel(
            fetchFeed: FetchFeedUseCase(repository: repository), launchPosition: { await hold.wait() })
        let load = Task { await viewModel.loadIfNeeded() }
        try await Task.sleep(for: .milliseconds(30))
        #expect(repository.fetchCount == 0)

        hold.release(position)
        await load.value

        #expect(repository.positions == [position])
    }

    /// The position is the launch's, as the seed is: every feed request after the first one carries the same.
    @Test func everyFeedRequestOfALaunchCarriesTheSamePosition() async {
        let clip = FeedVideo(streamURL: URL(string: "https://example.com/a.mp4")!)
        let repository = RecordingFeedRepository(result: .success(FeedPage(items: [clip], hasMore: true)))
        let position = ViewerPosition(latitude: 13.76, longitude: 100.5)
        let viewModel = VideoFeedViewModel(
            fetchFeed: FetchFeedUseCase(repository: repository), seedProvider: { 1234 }, launchPosition: { position })

        await viewModel.loadIfNeeded()
        await viewModel.loadMoreIfNearEnd(currentIndex: 0)
        await viewModel.syncHeadWithServer()
        await viewModel.reload()

        #expect(repository.positions == [position, position, position, position])
        #expect(repository.seeds == [1234, 1234, 1234, 1234])
    }

    /// A viewer who was let through without a position (no fix in time) is not asked again: the first answer, even a
    /// nil, is the launch's, across a sign-in or sign-out too.
    @Test func aGivenUpPositionIsKeptAndTheClosureIsAskedOnce() async {
        let repository = RecordingFeedRepository(result: .success(FeedPage(items: [], hasMore: false)))
        var asked = 0
        let viewModel = VideoFeedViewModel(
            fetchFeed: FetchFeedUseCase(repository: repository),
            launchPosition: {
                asked += 1
                return nil
            })

        await viewModel.loadIfNeeded()
        await viewModel.restartForSessionChange().value
        await viewModel.loadIfNeeded()

        #expect(repository.positions == [nil, nil])
        #expect(asked == 1)
    }

    /// Another viewer follows other people and likes other clips: a new order, from the same place.
    @Test func aSessionChangeKeepsThePositionAndDrawsANewSeed() async {
        var drawn: [UInt32] = [1, 2]
        let repository = RecordingFeedRepository(result: .success(FeedPage(items: [], hasMore: false)))
        let position = ViewerPosition(latitude: 13.76, longitude: 100.5)
        let viewModel = VideoFeedViewModel(
            fetchFeed: FetchFeedUseCase(repository: repository), seedProvider: { drawn.removeFirst() },
            launchPosition: { position })

        await viewModel.loadIfNeeded()
        await viewModel.restartForSessionChange().value

        #expect(repository.positions == [position, position])
        #expect(repository.seeds == [1, 2])
    }

    /// A session change while the gate is still holding the first load: the load the change cancelled gives way to the
    /// one it started, so the Worker is asked once.
    @Test(.timeLimit(.minutes(1)))
    func aSessionChangeWhileTheGateHoldsTheLoadLoadsOnce() async throws {
        let clip = FeedVideo(streamURL: URL(string: "https://example.com/a.mp4")!)
        let repository = RecordingFeedRepository(result: .success(FeedPage(items: [clip], hasMore: false)))
        let position = ViewerPosition(latitude: 13.76, longitude: 100.5)
        let hold = PositionHold()
        let viewModel = VideoFeedViewModel(
            fetchFeed: FetchFeedUseCase(repository: repository), launchPosition: { await hold.wait() })
        let first = Task { await viewModel.loadIfNeeded() }
        try await Task.sleep(for: .milliseconds(30))
        let restart = viewModel.restartForSessionChange()
        try await Task.sleep(for: .milliseconds(30))
        #expect(repository.fetchCount == 0)

        hold.release(position)
        await first.value
        await restart.value

        #expect(repository.positions == [position])
        #expect(viewModel.videos.count == 1)
    }

    /// A reload that runs before the gate has answered (a clip whose upload finished while the app was closed reloads the
    /// feed as the app opens) waits for the answer too: a page without the position is the pure shuffle, and the pages
    /// after it, which carry the position, would never show the leads it left out. Which of the two reaches the gate
    /// first is not fixed (the first load starts a task of its own), and when the reload is first the first load finds
    /// the list already loaded and gives way, so the test counts no request: it asks that none went out before the
    /// answer and that every one carried it.
    @Test(.timeLimit(.minutes(1)))
    func aReloadBeforeTheGateHasAnsweredWaitsForTheAnswerToo() async {
        let clip = FeedVideo(streamURL: URL(string: "https://example.com/a.mp4")!)
        let repository = RecordingFeedRepository(result: .success(FeedPage(items: [clip], hasMore: false)))
        let position = ViewerPosition(latitude: 13.76, longitude: 100.5)
        let hold = PositionHold()
        let viewModel = VideoFeedViewModel(
            fetchFeed: FetchFeedUseCase(repository: repository), launchPosition: { await hold.wait() })
        let first = Task { await viewModel.loadIfNeeded() }
        let reload = Task { await viewModel.reload() }
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while hold.waiterCount < 2, ContinuousClock.now < deadline {
            await Task.yield()
        }
        #expect(hold.waiterCount == 2)
        #expect(repository.fetchCount == 0)

        hold.release(position)
        await first.value
        await reload.value

        #expect(!repository.positions.isEmpty)
        #expect(repository.positions.allSatisfy { $0 == position })
        #expect(viewModel.videos.count == 1)
    }

    /// The map's pins are not the feed: even when the launch has a position, asking for them sends none.
    @Test func theMapPinsAreAskedForWithoutAPosition() async {
        let repository = RecordingFeedRepository(result: .success(FeedPage(items: [], hasMore: false)))
        let position = ViewerPosition(latitude: 13.76, longitude: 100.5)
        let viewModel = VideoFeedViewModel(
            fetchFeed: FetchFeedUseCase(repository: repository), launchPosition: { position })

        await viewModel.loadIfNeeded()
        await viewModel.loadMapClips(country: nil)

        #expect(repository.positions == [position, nil])
    }

    /// Without a gate (a preview, a test) the load does not wait for anything.
    @Test(.timeLimit(.minutes(1)))
    func withoutALaunchPositionTheLoadDoesNotWait() async {
        let repository = RecordingFeedRepository(result: .success(FeedPage(items: [], hasMore: false)))
        let viewModel = VideoFeedViewModel(fetchFeed: FetchFeedUseCase(repository: repository))

        await viewModel.loadIfNeeded()

        #expect(repository.positions == [nil])
    }

    // MARK: A post the viewer has just uploaded

    private func clipAt(_ name: String) -> FeedVideo {
        FeedVideo(streamURL: URL(string: "https://example.com/\(name).mp4")!)
    }

    /// A ranked page may not hold the post just uploaded, and would not put it first if it did.
    @Test func placeFirstMovesAPostTheListHoldsToTheFrontWithoutDuplicatingIt() async {
        let a = clipAt("a")
        let b = clipAt("b")
        let c = clipAt("c")
        let repository = RecordingFeedRepository(result: .success(FeedPage(items: [a, b, c], hasMore: false)))
        let viewModel = VideoFeedViewModel(fetchFeed: FetchFeedUseCase(repository: repository))
        await viewModel.reload()

        viewModel.placeFirst(c)

        #expect(viewModel.videos.map(\.id) == [c.id, a.id, b.id])
    }

    @Test func placeFirstAddsAPostTheListDoesNotHold() async {
        let a = clipAt("a")
        let b = clipAt("b")
        let x = clipAt("x")
        let repository = RecordingFeedRepository(result: .success(FeedPage(items: [a, b], hasMore: false)))
        let viewModel = VideoFeedViewModel(fetchFeed: FetchFeedUseCase(repository: repository))
        await viewModel.reload()

        viewModel.placeFirst(x)

        #expect(viewModel.videos.map(\.id) == [x.id, a.id, b.id])
    }

    /// The copy the list holds is the server's latest word about the post, so it is the one that goes first.
    @Test func placeFirstKeepsTheCopyTheListHoldsOfThatPost() async {
        let id = UUID()
        let url = URL(string: "https://example.com/c.mp4")!
        let held = FeedVideo(id: id, streamURL: url, authorName: "@held")
        let given = FeedVideo(id: id, streamURL: url, authorName: "@given")
        let repository = RecordingFeedRepository(
            result: .success(FeedPage(items: [clipAt("a"), held], hasMore: false)))
        let viewModel = VideoFeedViewModel(fetchFeed: FetchFeedUseCase(repository: repository))
        await viewModel.reload()

        viewModel.placeFirst(given)

        #expect(viewModel.videos.count == 2)
        #expect(viewModel.videos.first?.authorName == "@held")
    }

    @Test func placeFirstLeavesAFeedThatHasNotLoadedAlone() async {
        let repository = RecordingFeedRepository(result: .failure(StubError.feedFailed))
        let viewModel = VideoFeedViewModel(fetchFeed: FetchFeedUseCase(repository: repository))
        await viewModel.reload()

        viewModel.placeFirst(clipAt("x"))

        #expect(viewModel.videos.isEmpty)
    }

    /// The upload hands its new post to `placeFirst`, and the viewer may have chosen a filter while it finished. The post
    /// may not match that filter, and a post that does not match must not be on the screen, the viewer's own new upload
    /// included: a filtered list is left alone, and nothing is asked for. With no filter on the post goes first again.
    @Test func placeFirstLeavesAFilteredListAlone() async {
        let ordinary = [clipAt("a"), clipAt("b")]
        let women = [clipAt("w1"), clipAt("w2")]
        let x = clipAt("x")
        let repository = RecordingFeedRepository(result: .success(FeedPage(items: ordinary, hasMore: false)))
        let viewModel = VideoFeedViewModel(fetchFeed: FetchFeedUseCase(repository: repository))
        await viewModel.reload()
        repository.result = .success(FeedPage(items: women, hasMore: false))
        await viewModel.setSexFilter(.female)
        #expect(viewModel.videos == women)
        let requestsBefore = repository.fetchCount

        viewModel.placeFirst(x)

        #expect(viewModel.videos == women, "a post the filter may not allow was put on the filtered list")
        #expect(repository.fetchCount == requestsBefore, "placing a post asks for nothing")

        repository.result = .success(FeedPage(items: ordinary, hasMore: false))
        await viewModel.clearFilters()
        viewModel.placeFirst(x)

        #expect(viewModel.videos == [x] + ordinary, "with no filter on the post goes first, as it always did")
    }

    // MARK: A page of posts the feed already holds

    /// The order can move between two pages (an unfollow, a deleted post, the hour), and the page after the last post the
    /// feed holds may then be nothing but posts it already has. Asking for that page again would give the same page at
    /// every swipe and the feed would stop growing, so the next request goes on from that page's own last post.
    @Test func aPageOfPostsTheFeedAlreadyHoldsDoesNotStallThePaging() async {
        let a = clipAt("a")
        let b = clipAt("b")
        let c = clipAt("c")
        let d = clipAt("d")
        let e = clipAt("e")
        let f = clipAt("f")
        let repository = ScriptedPagesRepository(pages: [
            nil: FeedPage(items: [a, b], hasMore: true),
            b.id: FeedPage(items: [c, d], hasMore: true),
            // The order moved: b and a now come after d.
            d.id: FeedPage(items: [b, a], hasMore: true),
            a.id: FeedPage(items: [e, f], hasMore: false),
        ])
        let viewModel = VideoFeedViewModel(fetchFeed: FetchFeedUseCase(repository: repository, defaultLimit: 2))
        await viewModel.reload()

        await viewModel.loadMoreIfNearEnd(currentIndex: 1)
        #expect(
            viewModel.videos.map(\.id) == [a, b, c, d].map(\.id), "a page of new posts is one request, not a read-ahead"
        )
        #expect(repository.requestedCursors == [nil, b.id])

        await viewModel.loadMoreIfNearEnd(currentIndex: 3)
        #expect(viewModel.videos.map(\.id) == [a, b, c, d, e, f].map(\.id))
        #expect(repository.requestedCursors == [nil, b.id, d.id, a.id])
    }

    /// A page that ends at the post the request started from gives no other place to go on from, so it is not asked for
    /// again within the same swipe.
    @Test func aPageThatEndsWhereTheRequestStartedIsNotAskedForAgain() async {
        let a = clipAt("a")
        let b = clipAt("b")
        let repository = ScriptedPagesRepository(pages: [
            nil: FeedPage(items: [a, b], hasMore: true),
            b.id: FeedPage(items: [a, b], hasMore: true),
        ])
        let viewModel = VideoFeedViewModel(fetchFeed: FetchFeedUseCase(repository: repository, defaultLimit: 2))
        await viewModel.reload()

        await viewModel.loadMoreIfNearEnd(currentIndex: 1)

        #expect(repository.requestedCursors == [nil, b.id])
    }

    /// Pages that go round in a circle of posts the feed holds must still end: a few requests, then the feed waits for
    /// the next swipe.
    @Test(.timeLimit(.minutes(1)))
    func pagingGivesUpAfterAFewPagesOfPostsTheFeedAlreadyHolds() async {
        let a = clipAt("a")
        let b = clipAt("b")
        let repository = ScriptedPagesRepository(pages: [
            nil: FeedPage(items: [a, b], hasMore: true),
            a.id: FeedPage(items: [b], hasMore: true),
            b.id: FeedPage(items: [a], hasMore: true),
        ])
        let viewModel = VideoFeedViewModel(fetchFeed: FetchFeedUseCase(repository: repository, defaultLimit: 2))
        await viewModel.reload()

        await viewModel.loadMoreIfNearEnd(currentIndex: 1)

        #expect(viewModel.videos.map(\.id) == [a.id, b.id])
        #expect(repository.requestedCursors.count == 1 + 5, "the reload, then five requests for one swipe")
    }

    // MARK: The filters of the feed: the sex and the country of a post's author

    /// Runs `call`, which makes one feed request, answers that request with `page` and waits for the call to finish.
    private func answeringItsRequest(
        _ page: FeedPage, of repository: HeldFeedRepository, during call: @escaping @MainActor () async -> Void
    ) async {
        let index = repository.requests.count
        let running = Task { @MainActor in await call() }
        await repository.waitForRequests(index + 1)
        repository.answer(index, with: page)
        await running.value
    }

    /// A choice loads the first page again, with the seed and the position of the launch so that the order is the ordinary
    /// one, and while that page is out the old list is gone and the spinner shows.
    @Test(.timeLimit(.minutes(1)))
    func choosingASexEmptiesTheFeedAndReloadsItWithTheSameSeedAndPosition() async {
        let ordinary = [clipAt("a"), clipAt("b")]
        let women = [clipAt("w")]
        let position = ViewerPosition(latitude: 13.76, longitude: 100.5)
        let repository = HeldFeedRepository()
        let viewModel = VideoFeedViewModel(
            fetchFeed: FetchFeedUseCase(repository: repository), seedProvider: { 1234 }, launchPosition: { position })
        await answeringItsRequest(FeedPage(items: ordinary, hasMore: false), of: repository) {
            await viewModel.loadIfNeeded()
        }
        #expect(viewModel.videos == ordinary)

        let choice = Task { await viewModel.setSexFilter(.female) }
        await repository.waitForRequests(2)

        #expect(viewModel.videos.isEmpty, "the posts of the old filter are gone while the new first page is out")
        #expect(viewModel.loadState == .loading)
        #expect(viewModel.sexFilter == .female)
        #expect(viewModel.countryFilter == nil)
        #expect(viewModel.isFiltering)
        #expect(repository.requests.count == 2)
        #expect(
            repository.requests.last
                == HeldFeedRepository.Request(
                    cursor: nil, country: nil, sex: .female, seed: 1234, position: position))

        repository.answer(1, with: FeedPage(items: women, hasMore: false))
        await choice.value
        #expect(viewModel.videos == women)
        #expect(viewModel.loadState == .loaded)
    }

    @Test func choosingACountryAndASexAsksForBoth() async {
        let repository = RecordingFeedRepository(result: .success(FeedPage(items: [clipAt("a")], hasMore: false)))
        let viewModel = VideoFeedViewModel(fetchFeed: FetchFeedUseCase(repository: repository), seedProvider: { 1234 })
        await viewModel.reload()

        await viewModel.setCountryFilter("TH")
        await viewModel.setSexFilter(.female)

        #expect(repository.countries == [nil, "TH", "TH"])
        #expect(repository.sexes == [nil, nil, .female])
        #expect(repository.cursors == [nil, nil, nil])
        #expect(repository.seeds == [1234, 1234, 1234])
        #expect(viewModel.countryFilter == "TH")
        #expect(viewModel.sexFilter == .female)
        #expect(viewModel.isFiltering)
    }

    /// Every page of a filtered feed is cut from the filtered feed: the next page and the head sync ask with the filters
    /// that are on, as the reload does.
    @Test func theNextPageAndTheHeadSyncCarryTheFilters() async {
        let a = clipAt("a")
        let repository = RecordingFeedRepository(result: .success(FeedPage(items: [a], hasMore: true)))
        let viewModel = VideoFeedViewModel(fetchFeed: FetchFeedUseCase(repository: repository), seedProvider: { 1234 })
        await viewModel.reload()
        await viewModel.setSexFilter(.female)
        await viewModel.setCountryFilter("TH")

        await viewModel.loadMoreIfNearEnd(currentIndex: 0)
        await viewModel.syncHeadWithServer()

        #expect(repository.cursors == [nil, nil, nil, a.id, nil], "reload, two choices, next page, head")
        #expect(repository.sexes == [nil, .female, .female, .female, .female])
        #expect(repository.countries == [nil, nil, "TH", "TH", "TH"])
        #expect(repository.seeds == [1234, 1234, 1234, 1234, 1234])
    }

    /// The first page of the ordinary feed is still on its way when the viewer chooses a sex. The page of the choice comes
    /// back first, and the ordinary page that comes back after it is not the feed that is on.
    @Test(.timeLimit(.minutes(1)))
    func aPageOfTheOldFilterThatArrivesLateIsDropped() async {
        let ordinary = clipAt("ordinary")
        let woman = clipAt("woman")
        let repository = HeldFeedRepository()
        let viewModel = VideoFeedViewModel(fetchFeed: FetchFeedUseCase(repository: repository))
        let load = Task { await viewModel.reload() }
        await repository.waitForRequests(1)
        let choice = Task { await viewModel.setSexFilter(.female) }
        await repository.waitForRequests(2)
        repository.answer(1, with: FeedPage(items: [woman], hasMore: false))
        await choice.value
        #expect(viewModel.videos == [woman])

        repository.answer(0, with: FeedPage(items: [ordinary], hasMore: false))
        await load.value

        #expect(viewModel.videos == [woman], "a post of another filter is on the screen")
        #expect(viewModel.loadState == .loaded)
        #expect(viewModel.sexFilter == .female)
    }

    /// Two choices in a row, with the page of each still out: the feed ends on the last choice whichever page comes back
    /// first, and the page of the first choice is not on the screen even for a moment.
    @Test(.timeLimit(.minutes(1)))
    func twoQuickChoicesEndOnTheLastOne() async {
        for firstPageComesFirst in [true, false] {
            let woman = clipAt("woman")
            let man = clipAt("man")
            let repository = HeldFeedRepository()
            let viewModel = VideoFeedViewModel(fetchFeed: FetchFeedUseCase(repository: repository))
            await answeringItsRequest(FeedPage(items: [clipAt("ordinary")], hasMore: false), of: repository) {
                await viewModel.reload()
            }
            let first = Task { await viewModel.setSexFilter(.female) }
            await repository.waitForRequests(2)
            let second = Task { await viewModel.setSexFilter(.male) }
            await repository.waitForRequests(3)

            if firstPageComesFirst {
                repository.answer(1, with: FeedPage(items: [woman], hasMore: false))
                await first.value
                #expect(viewModel.videos.isEmpty, "the first choice's page is on the screen while the second is out")
                #expect(viewModel.loadState == .loading)
                repository.answer(2, with: FeedPage(items: [man], hasMore: false))
            } else {
                repository.answer(2, with: FeedPage(items: [man], hasMore: false))
                await second.value
                repository.answer(1, with: FeedPage(items: [woman], hasMore: false))
            }
            await first.value
            await second.value

            #expect(viewModel.videos == [man], "the last choice wins (first page first: \(firstPageComesFirst))")
            #expect(viewModel.sexFilter == .male)
            #expect(viewModel.loadState == .loaded)
        }
    }

    /// A next page of the ordinary feed is out when the viewer chooses a sex. Once the filtered feed is up and has a next
    /// page out of its own, the old one comes back: it adds nothing, and it does not end the loading of the page that is
    /// still out (`loadNextPage` only lets go of its flags when it is the current one).
    @Test(.timeLimit(.minutes(1)))
    func aNextPageOfTheOldFilterThatArrivesLateIsDropped() async {
        let a = clipAt("a")
        let b = clipAt("b")
        let c = clipAt("c")
        let f1 = clipAt("f1")
        let f2 = clipAt("f2")
        let f3 = clipAt("f3")
        let repository = HeldFeedRepository()
        let viewModel = VideoFeedViewModel(fetchFeed: FetchFeedUseCase(repository: repository), seedProvider: { 1234 })
        await answeringItsRequest(FeedPage(items: [a, b], hasMore: true), of: repository) {
            await viewModel.reload()
        }
        let oldNextPage = Task { await viewModel.loadMoreIfNearEnd(currentIndex: 1) }
        await repository.waitForRequests(2)
        #expect(repository.requests.last?.cursor == b.id)
        #expect(viewModel.isLoadingMore)

        let choice = Task { await viewModel.setSexFilter(.female) }
        await repository.waitForRequests(3)
        repository.answer(2, with: FeedPage(items: [f1, f2], hasMore: true))
        await choice.value
        #expect(viewModel.videos == [f1, f2])
        #expect(!viewModel.isLoadingMore, "the reload has let go of the old page")

        let newNextPage = Task { await viewModel.loadMoreIfNearEnd(currentIndex: 1) }
        await repository.waitForRequests(4)
        #expect(
            repository.requests.last
                == HeldFeedRepository.Request(
                    cursor: f2.id, country: nil, sex: .female, seed: 1234, position: nil))
        #expect(viewModel.isLoadingMore)

        repository.answer(1, with: FeedPage(items: [c], hasMore: false))
        await oldNextPage.value
        #expect(viewModel.videos == [f1, f2], "a post of the old filter was added to the filtered feed")
        #expect(viewModel.isLoadingMore, "the old page ended the loading of the next page of the new filter")

        repository.answer(3, with: FeedPage(items: [f3], hasMore: false))
        await newNextPage.value
        #expect(viewModel.videos == [f1, f2, f3])
        #expect(!viewModel.isLoadingMore)
    }

    /// A head sync of the ordinary feed is out when the viewer chooses a sex. Its page, which comes back after the page
    /// of the choice, is not merged into the filtered feed.
    @Test(.timeLimit(.minutes(1)))
    func aHeadSyncOfTheOldFilterThatArrivesLateIsDropped() async {
        let a = clipAt("a")
        let b = clipAt("b")
        let fresh = clipAt("fresh")
        let woman = clipAt("woman")
        let repository = HeldFeedRepository()
        let viewModel = VideoFeedViewModel(fetchFeed: FetchFeedUseCase(repository: repository))
        await answeringItsRequest(FeedPage(items: [a, b], hasMore: false), of: repository) {
            await viewModel.reload()
        }
        let sync = Task { await viewModel.syncHeadWithServer() }
        await repository.waitForRequests(2)
        let choice = Task { await viewModel.setSexFilter(.female) }
        await repository.waitForRequests(3)
        repository.answer(2, with: FeedPage(items: [woman], hasMore: false))
        await choice.value
        #expect(viewModel.videos == [woman])

        repository.answer(1, with: FeedPage(items: [fresh, a, b], hasMore: false))
        await sync.value

        #expect(viewModel.videos == [woman], "the head of the old filter was merged into the filtered feed")
        #expect(viewModel.sexFilter == .female)
    }

    /// The buttons exist as soon as the saved clips are on screen, while the refresh that follows a cached start is still
    /// out. A choice made then is not undone by that refresh.
    @Test(.timeLimit(.minutes(1)))
    func aCachedStartRefreshThatArrivesAfterAFilterWasChosenIsDropped() async throws {
        let cached = clipAt("cached")
        let fresh = clipAt("fresh")
        let woman = clipAt("woman")
        let repository = HeldFeedRepository()
        let viewModel = VideoFeedViewModel(
            fetchFeed: FetchFeedUseCase(repository: repository), startupCache: FillRecordingCache(saved: [cached]))
        await viewModel.loadIfNeeded()
        await repository.waitForRequests(1)
        #expect(viewModel.videos == [cached])
        #expect(viewModel.hasLoadedFirstPage, "the saved clips are a first page: the buttons are up")
        let choice = Task { await viewModel.setSexFilter(.female) }
        await repository.waitForRequests(2)
        repository.answer(1, with: FeedPage(items: [woman], hasMore: false))
        await choice.value
        #expect(viewModel.videos == [woman])

        repository.answer(0, with: FeedPage(items: [fresh, cached], hasMore: false))
        // The refresh runs in a task of its own that nothing waits for: give it its turn.
        try await Task.sleep(for: .milliseconds(100))

        #expect(viewModel.videos == [woman], "the refresh of the ordinary feed was merged into the filtered feed")
    }

    @Test func choosingTheSameValueTwiceMakesNoSecondRequest() async {
        let repository = RecordingFeedRepository(result: .success(FeedPage(items: [clipAt("a")], hasMore: false)))
        let viewModel = VideoFeedViewModel(fetchFeed: FetchFeedUseCase(repository: repository))
        await viewModel.reload()

        // All, when it is All already.
        await viewModel.setSexFilter(nil)
        await viewModel.setCountryFilter(nil)
        #expect(repository.fetchCount == 1)

        await viewModel.setSexFilter(.female)
        await viewModel.setSexFilter(.female)
        #expect(repository.fetchCount == 2)

        await viewModel.setCountryFilter("TH")
        await viewModel.setCountryFilter("TH")
        #expect(repository.fetchCount == 3)

        await viewModel.setSexFilter(nil)
        await viewModel.setSexFilter(nil)
        #expect(repository.fetchCount == 4)
        #expect(repository.sexes == [nil, .female, .female, nil])
        #expect(viewModel.videos.count == 1, "a choice that changes nothing leaves the feed as it is")
    }

    /// "Show all" brings the ordinary feed back with one request, however many filters were on, and asks for nothing when
    /// none is.
    @Test func clearFiltersShowsEverythingAgainAndDoesNothingWhenNoneIsOn() async throws {
        let ordinary = [clipAt("a"), clipAt("b")]
        let filtered = [clipAt("f")]
        let repository = RecordingFeedRepository(result: .success(FeedPage(items: ordinary, hasMore: false)))
        let viewModel = VideoFeedViewModel(fetchFeed: FetchFeedUseCase(repository: repository))
        await viewModel.reload()

        await viewModel.clearFilters()
        #expect(repository.fetchCount == 1, "no filter is on: nothing to ask for")
        #expect(viewModel.videos == ordinary)

        repository.result = .success(FeedPage(items: filtered, hasMore: false))
        await viewModel.setSexFilter(.female)
        await viewModel.setCountryFilter("TH")
        #expect(repository.fetchCount == 3)
        #expect(viewModel.videos == filtered)

        repository.result = .success(FeedPage(items: ordinary, hasMore: false))
        await viewModel.clearFilters()

        #expect(repository.fetchCount == 4, "both filters are cleared with one request, not one each")
        let lastSex = try #require(repository.sexes.last)
        let lastCountry = try #require(repository.countries.last)
        #expect(lastSex == nil)
        #expect(lastCountry == nil)
        #expect(viewModel.sexFilter == nil)
        #expect(viewModel.countryFilter == nil)
        #expect(!viewModel.isFiltering)
        #expect(viewModel.videos == ordinary)
        #expect(viewModel.loadState == .loaded)
    }

    /// Another viewer starts from All, as a new launch does: a sign-in or sign-out resets the model, and the load that
    /// follows asks for the ordinary feed.
    @Test func aSessionChangeClearsTheFilters() async throws {
        let ordinary = [clipAt("a")]
        let repository = RecordingFeedRepository(result: .success(FeedPage(items: ordinary, hasMore: false)))
        let viewModel = VideoFeedViewModel(fetchFeed: FetchFeedUseCase(repository: repository))
        await viewModel.reload()
        await viewModel.setSexFilter(.female)
        await viewModel.setCountryFilter("TH")
        #expect(viewModel.isFiltering)

        viewModel.resetForSessionChange()

        #expect(viewModel.sexFilter == nil)
        #expect(viewModel.countryFilter == nil)
        #expect(!viewModel.isFiltering)
        #expect(viewModel.videos.isEmpty)

        // The way the app does it: one task that resets the model and loads the new viewer's feed.
        let other = VideoFeedViewModel(fetchFeed: FetchFeedUseCase(repository: repository))
        await other.reload()
        await other.setSexFilter(.male)
        await other.setCountryFilter("FR")
        #expect(other.isFiltering)
        let requestsBefore = repository.fetchCount

        await other.restartForSessionChange().value

        #expect(!other.isFiltering)
        #expect(repository.fetchCount == requestsBefore + 1, "the new session loads its feed once")
        let lastSex = try #require(repository.sexes.last)
        let lastCountry = try #require(repository.countries.last)
        #expect(lastSex == nil)
        #expect(lastCountry == nil)
        #expect(other.videos == ordinary)
    }

    @Test func aFilterThatMatchesNothingEndsLoadedAndEmptyWithTheFilterOn() async {
        let repository = RecordingFeedRepository(result: .success(FeedPage(items: [clipAt("a")], hasMore: true)))
        let viewModel = VideoFeedViewModel(fetchFeed: FetchFeedUseCase(repository: repository))
        await viewModel.reload()
        repository.result = .success(FeedPage(items: [], hasMore: false))

        await viewModel.setSexFilter(.female)

        #expect(viewModel.videos.isEmpty)
        #expect(viewModel.loadState == .loaded, "an empty answer is an answer: neither the spinner nor the error")
        #expect(viewModel.sexFilter == .female)
        #expect(viewModel.isFiltering)
        #expect(viewModel.hasLoadedFirstPage)
    }

    /// The two buttons are up from the first page on, whatever happens to the list under a filter.
    @Test(.timeLimit(.minutes(1)))
    func theFirstPageLatchSurvivesFiltersAndReloadsAndResetsWithTheSession() async {
        let repository = HeldFeedRepository()
        let viewModel = VideoFeedViewModel(fetchFeed: FetchFeedUseCase(repository: repository))
        #expect(!viewModel.hasLoadedFirstPage)
        let load = Task { await viewModel.loadIfNeeded() }
        await repository.waitForRequests(1)
        #expect(!viewModel.hasLoadedFirstPage, "the first page is still out")
        repository.answer(0, with: FeedPage(items: [clipAt("a")], hasMore: false))
        await load.value
        #expect(viewModel.hasLoadedFirstPage)

        // A filtered reload is out: the list is empty and the spinner shows, and the buttons stay.
        let choice = Task { await viewModel.setSexFilter(.female) }
        await repository.waitForRequests(2)
        #expect(viewModel.videos.isEmpty)
        #expect(viewModel.loadState == .loading)
        #expect(viewModel.hasLoadedFirstPage)

        // Back to All while it is out: no filter is on any more, and the buttons stay.
        let back = Task { await viewModel.setSexFilter(nil) }
        await repository.waitForRequests(3)
        #expect(!viewModel.isFiltering)
        #expect(viewModel.hasLoadedFirstPage)
        repository.answer(1, with: FeedPage(items: [clipAt("w")], hasMore: false))
        repository.answer(2, with: FeedPage(items: [clipAt("b")], hasMore: false))
        await choice.value
        await back.value
        #expect(viewModel.hasLoadedFirstPage)

        // A filtered reload that failed: the buttons stay, so the filter can be changed.
        let failing = Task { await viewModel.setCountryFilter("TH") }
        await repository.waitForRequests(4)
        repository.fail(3, with: StubError.feedFailed)
        await failing.value
        #expect(viewModel.loadState == .failed("feed failed"))
        #expect(viewModel.hasLoadedFirstPage)

        viewModel.resetForSessionChange()
        #expect(!viewModel.hasLoadedFirstPage)
    }

    /// The error screen's "Try again" calls `reload()`: it asks with the filter that is on, which a failure does not lift.
    @Test func aFailedFilteredReloadKeepsTheFilterForTryAgain() async {
        let woman = clipAt("woman")
        let repository = RecordingFeedRepository(result: .success(FeedPage(items: [clipAt("a")], hasMore: false)))
        let viewModel = VideoFeedViewModel(fetchFeed: FetchFeedUseCase(repository: repository))
        await viewModel.reload()
        repository.result = .failure(StubError.feedFailed)

        await viewModel.setSexFilter(.female)

        #expect(viewModel.loadState == .failed("feed failed"))
        #expect(viewModel.videos.isEmpty)
        #expect(viewModel.sexFilter == .female)
        #expect(viewModel.isFiltering)

        repository.result = .success(FeedPage(items: [woman], hasMore: false))
        await viewModel.reload()

        #expect(repository.sexes == [nil, .female, .female])
        #expect(viewModel.videos == [woman])
        #expect(viewModel.loadState == .loaded)
    }

    /// The saved clips are the launch's feed, which is never filtered: while a filter is on nothing is saved, and the
    /// session's one fill is still there for the unfiltered feed the viewer comes back to. The saved clips are read once,
    /// by the first load, and not for a choice.
    @Test(.timeLimit(.minutes(1)))
    func noClipIsSavedForTheNextLaunchWhileAFilterIsOn() async throws {
        let ordinary = (0..<3).map { clipAt("ordinary\($0)") }
        let filtered = (0..<3).map { clipAt("filtered\($0)") }
        let repository = RecordingFeedRepository(result: .success(FeedPage(items: ordinary, hasMore: false)))
        let cache = FillRecordingCache()
        let viewModel = VideoFeedViewModel(fetchFeed: FetchFeedUseCase(repository: repository), startupCache: cache)
        await viewModel.loadIfNeeded()
        repository.result = .success(FeedPage(items: filtered, hasMore: false))
        await viewModel.setSexFilter(.female)
        #expect(viewModel.videos == filtered)

        viewModel.prepareStartupCache(currentIndex: 0)

        repository.result = .success(FeedPage(items: ordinary, hasMore: false))
        await viewModel.clearFilters()
        #expect(viewModel.videos == ordinary)
        viewModel.prepareStartupCache(currentIndex: 0)
        // The fill waits a few seconds after playback starts.
        let deadline = ContinuousClock.now.advanced(by: .seconds(10))
        while cache.storeCount == 0 && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }

        #expect(cache.storeCount == 1)
        #expect(cache.stored == Array(ordinary.dropFirst()), "what was saved is the unfiltered feed's next two clips")
        #expect(cache.readCount == 1, "only the first load reads the saved clips")
    }

    /// A first load has no filter on, so the saved clips answer it as they always did.
    @Test func theStartupCacheStillAnswersAnUnfilteredFirstLoad() async throws {
        let cached = clipAt("cached")
        let repository = RecordingFeedRepository(result: .success(FeedPage(items: [cached], hasMore: false)))
        let cache = FillRecordingCache(saved: [cached])
        let viewModel = VideoFeedViewModel(fetchFeed: FetchFeedUseCase(repository: repository), startupCache: cache)

        await viewModel.loadIfNeeded()

        #expect(viewModel.restoredStartupCache)
        #expect(viewModel.videos == [cached])
        #expect(viewModel.loadState == .loaded)
        #expect(viewModel.hasLoadedFirstPage, "the saved clips are a first page: the buttons are up")
        #expect(!viewModel.isFiltering)
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while repository.fetchCount == 0 && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(repository.sexes == [nil], "the refresh that follows is the ordinary feed")
        #expect(repository.countries == [nil])
    }

    /// No log line says which sex or which country is chosen. The log is shared with every suite that runs at the same
    /// time, and some of those log feed URLs with `country=TH`, so this reads only what the feed's own categories wrote
    /// after the test began, and looks for the country as a word of its own.
    @Test(.timeLimit(.minutes(1)))
    func noLogLineNamesTheFilter() async throws {
        let marker = clipAt("logged")
        let repository = RecordingFeedRepository(result: .success(FeedPage(items: [marker], hasMore: false)))
        let viewModel = VideoFeedViewModel(fetchFeed: FetchFeedUseCase(repository: repository))
        await viewModel.reload()
        let knownBefore = Set(AppLogStore.shared.entries.map(\.id))

        await viewModel.setSexFilter(.female)
        await viewModel.setCountryFilter("TH")
        await viewModel.setSexFilter(nil)
        let knownBeforeLastReload = Set(AppLogStore.shared.entries.map(\.id))
        await viewModel.clearFilters()

        // `AppLog` writes from a task of its own, in the order of the calls: once the line of the last reload of this
        // test is in the log, every line of the choices before it is too. Only this test's feed holds `marker`, and only
        // a line that was not there before the last reload can be that reload's, whatever other suites wrote meanwhile
        // and however many older lines the shared log has let go.
        let lastReloadLogged = {
            AppLogStore.shared.entries.contains {
                !knownBeforeLastReload.contains($0.id) && $0.message.contains(marker.id.uuidString)
            }
        }
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while !lastReloadLogged() && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(lastReloadLogged(), "the last choice's reload never reached the log")

        let written = AppLogStore.shared.entries.filter {
            !knownBefore.contains($0.id) && ($0.category == "feed" || $0.category == "startup.cache")
        }
        #expect(written.contains { $0.message.contains("filter changed") }, "a choice is logged, without its value")
        let namesTheSex = written.contains { $0.message.range(of: "female", options: .caseInsensitive) != nil }
        let namesTheCountry = written.contains {
            $0.message.range(of: #"\bTH\b"#, options: [.regularExpression, .caseInsensitive]) != nil
        }
        #expect(!namesTheSex, "a log line says which sex is chosen")
        #expect(!namesTheCountry, "a log line says which country is chosen")
    }
}

/// A repository that answers each cursor with a page of its own, and remembers which cursors it was asked for.
private final class ScriptedPagesRepository: FeedRepository, @unchecked Sendable {
    private let pages: [UUID?: FeedPage]
    private(set) var requestedCursors: [UUID?] = []

    init(pages: [UUID?: FeedPage]) { self.pages = pages }

    func fetchFeed(limit: Int, cursor: UUID?) async throws -> FeedPage {
        requestedCursors.append(cursor)
        return pages[cursor] ?? FeedPage(items: [], hasMore: false)
    }
}

/// A feed repository that answers no request by itself: a request stays out until the test answers it, so a test can have
/// the page of one filter on its way while the viewer chooses another. It notes what each request carried, in order.
private final class HeldFeedRepository: FeedRepository, @unchecked Sendable {
    struct Request: Equatable {
        let cursor: UUID?
        let country: String?
        let sex: ProfileSex?
        let seed: UInt32?
        let position: ViewerPosition?
    }

    /// `fetchFeed` runs off the main actor while the tests read and answer from it, so both fields are only touched under
    /// `lock`.
    private let lock = NSLock()
    private var storedRequests: [Request] = []
    private var held: [Int: CheckedContinuation<FeedPage, Error>] = [:]

    var requests: [Request] { lock.withLock { storedRequests } }

    func fetchFeed(limit: Int, cursor: UUID?) async throws -> FeedPage {
        try await fetchFeed(limit: limit, cursor: cursor, country: nil, sex: nil, seed: nil, position: nil)
    }

    func fetchFeed(
        limit: Int, cursor: UUID?, country: String?, sex: ProfileSex?, seed: UInt32?, position: ViewerPosition?
    ) async throws -> FeedPage {
        try await withCheckedThrowingContinuation { continuation in
            lock.withLock {
                held[storedRequests.count] = continuation
                storedRequests.append(
                    Request(cursor: cursor, country: country, sex: sex, seed: seed, position: position))
            }
        }
    }

    /// Waits, without a clock to hang on, until `count` requests have been made, answered or not, and fails the test if
    /// they are not made within 5 seconds.
    func waitForRequests(_ count: Int, sourceLocation: SourceLocation = #_sourceLocation) async {
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while requests.count < count && ContinuousClock.now < deadline {
            await Task.yield()
        }
        let made = requests.count
        if made < count {
            Issue.record(
                "waited 5 s for \(count) feed requests, and only \(made) were made", sourceLocation: sourceLocation)
        }
    }

    func answer(_ index: Int, with page: FeedPage) {
        lock.withLock { held.removeValue(forKey: index) }?.resume(returning: page)
    }

    func fail(_ index: Int, with error: Error) {
        lock.withLock { held.removeValue(forKey: index) }?.resume(throwing: error)
    }
}

/// A startup cache that remembers how often it was read and what it was told to store.
private final class FillRecordingCache: FeedStartupCaching, @unchecked Sendable {
    private let saved: [FeedVideo]
    private(set) var readCount = 0
    private(set) var stored: [FeedVideo] = []
    private(set) var storeCount = 0

    init(saved: [FeedVideo] = []) { self.saved = saved }

    func cachedVideos() async -> [FeedVideo] {
        readCount += 1
        return saved
    }

    func store(_ videos: [FeedVideo]) async {
        stored = videos
        storeCount += 1
    }
}
