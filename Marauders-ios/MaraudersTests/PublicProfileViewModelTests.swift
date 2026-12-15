//
//  PublicProfileViewModelTests.swift
//  Marauders
//

import Foundation
import Testing

@testable import Marauders

@MainActor
struct PublicProfileViewModelTests {
    private func makeSUT(
        handle: String = "@friend",
        result: Result<PublicUserProfile, Error>
    ) -> (PublicProfileViewModel, StubUserProfileRepository) {
        let repository = StubUserProfileRepository(result: .success(UserProfile()))
        repository.publicResult = result
        let viewModel = PublicProfileViewModel(
            handle: handle,
            loadProfile: LoadPublicProfileUseCase(repository: repository)
        )
        return (viewModel, repository)
    }

    @Test func loadTransitionsToLoadedWithClips() async {
        let profile = PublicUserProfile(
            handle: "@friend",
            country: "TH",
            videoCount: 2,
            videos: [
                FeedVideo(streamURL: URL(string: "https://example.com/a.mp4")!)
            ]
        )
        let (viewModel, repository) = makeSUT(result: .success(profile))

        await viewModel.loadIfNeeded()

        #expect(viewModel.state == .loaded)
        #expect(viewModel.profile == profile)
        #expect(viewModel.clips.count == 1)
        #expect(repository.requestedHandles == ["@friend"])
    }

    @Test func loadFailureExposesMessage() async {
        let (viewModel, _) = makeSUT(result: .failure(StubError.feedFailed))

        await viewModel.loadIfNeeded()

        #expect(viewModel.state == .failed("feed failed"))
        #expect(viewModel.profile == nil)
    }

    @Test func aLoadFailureThatDoesNotDescribeItselfGetsTheGeneralText() async {
        struct Opaque: Error {}
        let (viewModel, _) = makeSUT(result: .failure(Opaque()))

        await viewModel.loadIfNeeded()

        #expect(viewModel.state == .failed("Couldn't load this profile"))
    }

    @Test func loadIfNeededOnlyLoadsOnce() async {
        let (viewModel, repository) = makeSUT(result: .success(PublicUserProfile(handle: "@friend")))

        await viewModel.loadIfNeeded()
        await viewModel.loadIfNeeded()

        #expect(repository.requestedHandles.count == 1)
    }

    @Test func reloadFetchesAgain() async {
        let (viewModel, repository) = makeSUT(result: .success(PublicUserProfile(handle: "@friend")))

        await viewModel.loadIfNeeded()
        await viewModel.reload()

        #expect(repository.requestedHandles.count == 2)
    }

    // MARK: - Follow

    private func friend(
        following: Bool? = false, followers: Int? = 3, isViewer: Bool? = false, followsViewer: Bool? = nil
    ) -> PublicUserProfile {
        PublicUserProfile(
            handle: "@friend", followerCount: followers, followingCount: followers == nil ? nil : 5,
            followedByViewer: following, followsViewer: followsViewer, isViewer: isViewer
        )
    }

    private func makeFollowingSUT(
        _ profile: PublicUserProfile,
        results: [Result<UserFollowChange, Error>] = [
            .success(UserFollowChange(following: true, followerCount: 4, viewerFollowingCount: 1))
        ]
    ) -> (PublicProfileViewModel, UserFollowsViewModel, StubUserFollowRepository) {
        let profiles = StubUserProfileRepository(result: .success(UserProfile()))
        profiles.publicResult = .success(profile)
        let followRepository = StubUserFollowRepository(results: results)
        let follows = UserFollowsViewModel(setFollow: SetUserFollowUseCase(repository: followRepository))
        let viewModel = PublicProfileViewModel(
            handle: "@friend", loadProfile: LoadPublicProfileUseCase(repository: profiles), follows: follows
        )
        return (viewModel, follows, followRepository)
    }

    private func waitUntilIdle(_ follows: UserFollowsViewModel) async {
        for _ in 0..<200 where follows.isBusy {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    @Test func someoneElsesProfileOffersFollowWithTheLoadedState() async {
        let (viewModel, _, _) = makeFollowingSUT(friend(following: false, followers: 3))

        await viewModel.loadIfNeeded()

        #expect(viewModel.canFollow)
        #expect(!viewModel.isFollowing)
        #expect(viewModel.followerCount == 3)
    }

    @Test func theViewersOwnProfileOffersNoFollow() async {
        let (viewModel, follows, _) = makeFollowingSUT(friend(isViewer: true))

        await viewModel.loadIfNeeded()
        viewModel.toggleFollow()

        #expect(!viewModel.canFollow)
        #expect(!follows.isBusy)
    }

    /// A Worker that predates follows sends no follow fields, and would refuse the request anyway.
    @Test func aProfileFromAWorkerWithoutFollowsOffersNoFollow() async {
        let (viewModel, _, _) = makeFollowingSUT(friend(following: nil, followers: nil, isViewer: nil))

        await viewModel.loadIfNeeded()

        #expect(!viewModel.canFollow)
        #expect(viewModel.followerCount == nil)
    }

    @Test func withoutTheSharedFollowsThereIsNoFollow() async {
        let (viewModel, _) = makeSUT(result: .success(friend()))

        await viewModel.loadIfNeeded()

        #expect(!viewModel.canFollow)
        #expect(viewModel.followerCount == 3)
    }

    @Test func followingShowsAtOnceAndTheWorkersCountOnceItAnswers() async {
        let (viewModel, follows, repository) = makeFollowingSUT(
            friend(following: false, followers: 3),
            results: [
                .success(UserFollowChange(following: true, followerCount: 10, viewerFollowingCount: 1))
            ])
        await viewModel.loadIfNeeded()

        viewModel.toggleFollow()
        #expect(viewModel.isFollowing)
        #expect(viewModel.followerCount == 4)

        await waitUntilIdle(follows)
        #expect(viewModel.isFollowing)
        #expect(viewModel.followerCount == 10)
        #expect(repository.calls.map(\.handle) == ["@friend"])
        #expect(repository.calls.map(\.following) == [true])
    }

    @Test func tappingFollowingStopsTheFollow() async {
        let (viewModel, follows, repository) = makeFollowingSUT(
            friend(following: true, followers: 3),
            results: [
                .success(UserFollowChange(following: false, followerCount: 2, viewerFollowingCount: 0))
            ])
        await viewModel.loadIfNeeded()

        viewModel.toggleFollow()
        await waitUntilIdle(follows)

        #expect(!viewModel.isFollowing)
        #expect(viewModel.followerCount == 2)
        #expect(repository.calls.map(\.following) == [false])
    }

    /// The feed's clips by this author say what the feed loaded; the profile's newer word is what their "+" shows.
    @Test func aLoadTellsTheFeedWhatTheWorkerSaysNow() async {
        let (viewModel, follows, _) = makeFollowingSUT(friend(following: true, followers: 3))

        await viewModel.loadIfNeeded()

        #expect(follows.isFollowing("@friend", fallback: false))
    }

    /// The reload after a sign-in can overtake a pull to refresh that started before it; the earlier load's answer is
    /// the older one and must not replace the newer.
    @Test func anOlderLoadThatAnswersLastDoesNotReplaceTheNewerOne() async {
        let repository = OverlappingProfileRepository(answers: [friend(following: false), friend(following: true)])
        let viewModel = PublicProfileViewModel(
            handle: "@friend", loadProfile: LoadPublicProfileUseCase(repository: repository))

        let older = Task { await viewModel.reload() }
        for _ in 0..<200 where repository.requests < 1 {
            try? await Task.sleep(for: .milliseconds(10))
        }
        await viewModel.reload()
        #expect(viewModel.profile?.followedByViewer == true)

        await repository.letTheFirstAnswerThrough()
        await older.value

        #expect(viewModel.profile?.followedByViewer == true)
        #expect(viewModel.state == .loaded)
    }

    @Test func aFollowMadeFromTheFeedShowsOnTheProfile() async {
        let (viewModel, follows, _) = makeFollowingSUT(friend(following: false, followers: 3))
        await viewModel.loadIfNeeded()

        follows.follow("@friend", fallback: false)

        #expect(viewModel.isFollowing)
        await waitUntilIdle(follows)
        #expect(viewModel.followerCount == 4)
    }

    // MARK: - Message

    /// Two people who follow each other may write to each other: the viewer follows the account, and it follows back.
    @Test func anAccountThatFollowsTheViewerBackCanBeMessaged() async {
        let (viewModel, _, _) = makeFollowingSUT(friend(following: true, followsViewer: true))

        await viewModel.loadIfNeeded()

        #expect(viewModel.canMessage)
    }

    @Test func anAccountThatDoesNotFollowTheViewerBackCannotBeMessaged() async {
        let (viewModel, _, _) = makeFollowingSUT(friend(following: true, followsViewer: false))

        await viewModel.loadIfNeeded()

        #expect(!viewModel.canMessage)
    }

    @Test func anAccountTheViewerDoesNotFollowCannotBeMessagedEvenIfItFollowsTheViewer() async {
        let (viewModel, _, _) = makeFollowingSUT(friend(following: false, followsViewer: true))

        await viewModel.loadIfNeeded()

        #expect(!viewModel.canMessage)
    }

    /// A Worker that predates the field sends nothing, so nothing is known about the account: no Message.
    @Test func aProfileFromAWorkerWithoutFollowsViewerOffersNoMessage() async {
        let (viewModel, _, _) = makeFollowingSUT(friend(following: true, followsViewer: nil))

        await viewModel.loadIfNeeded()

        #expect(!viewModel.canMessage)
    }

    @Test func theViewersOwnProfileOffersNoMessage() async {
        let (viewModel, _, _) = makeFollowingSUT(friend(following: true, isViewer: true, followsViewer: true))

        await viewModel.loadIfNeeded()

        #expect(!viewModel.canMessage)
    }

    /// What counts is whether the viewer follows the account now, not what the profile loaded with: unfollowing on this
    /// screen takes Message away at once, before the Worker has answered, and it stays away after.
    @Test func unfollowingOnThisScreenTakesMessageAway() async {
        let (viewModel, follows, _) = makeFollowingSUT(
            friend(following: true, followsViewer: true),
            results: [
                .success(UserFollowChange(following: false, followerCount: 2, viewerFollowingCount: 0))
            ])
        await viewModel.loadIfNeeded()
        #expect(viewModel.canMessage)

        viewModel.toggleFollow()
        #expect(!viewModel.canMessage)

        await waitUntilIdle(follows)
        #expect(!viewModel.canMessage)
    }

    /// And a follow made on this screen brings it in, as the account already follows the viewer back.
    @Test func followingOnThisScreenBringsMessageIn() async {
        let (viewModel, follows, _) = makeFollowingSUT(friend(following: false, followsViewer: true))
        await viewModel.loadIfNeeded()
        #expect(!viewModel.canMessage)

        viewModel.toggleFollow()
        #expect(viewModel.canMessage)

        await waitUntilIdle(follows)
        #expect(viewModel.canMessage)
    }

    // MARK: - A clip the viewer reported

    private func clip(_ name: String) -> FeedVideo {
        FeedVideo(streamURL: URL(string: "https://example.com/\(name).mp4")!, authorName: "@friend")
    }

    /// The grid drops the clip and the count keeps counting it, as the Worker's count does: counts are not filtered.
    @Test func aReportedClipLeavesTheGridAndTheCountStays() async {
        let clips = [clip("a"), clip("b"), clip("c")]
        let avatar = URL(string: "https://example.com/friend.jpg")
        let (viewModel, _) = makeSUT(
            result: .success(
                PublicUserProfile(
                    handle: "@friend", country: "TH", avatarURL: avatar, videoCount: 3, videos: clips,
                    followerCount: 4, followingCount: 5, followedByViewer: true, isViewer: false)))
        await viewModel.loadIfNeeded()

        viewModel.apply([.clip(clips[1].id)])

        #expect(viewModel.clips.map(\.id) == [clips[0].id, clips[2].id])
        #expect(
            viewModel.profile?.avatarURL == avatar, "the profile that is rebuilt without the clip keeps the picture")
        #expect(
            viewModel.profile
                == PublicUserProfile(
                    handle: "@friend", country: "TH", avatarURL: avatar, videoCount: 3, videos: [clips[0], clips[2]],
                    followerCount: 4, followingCount: 5, followedByViewer: true, isViewer: false))
    }

    /// The profile is rebuilt field by field without the clip; one it forgot to carry over would take Message away.
    @Test func aReportedClipLeavesCanMessageAsItWas() async {
        let clips = [clip("a"), clip("b")]
        let (viewModel, _, _) = makeFollowingSUT(
            PublicUserProfile(
                handle: "@friend", videoCount: 2, videos: clips, followerCount: 4, followingCount: 5,
                followedByViewer: true, followsViewer: true, isViewer: false))
        await viewModel.loadIfNeeded()
        #expect(viewModel.canMessage)

        viewModel.apply([.clip(clips[0].id)])

        #expect(viewModel.clips.map(\.id) == [clips[1].id])
        #expect(viewModel.profile?.followsViewer == true)
        #expect(viewModel.canMessage)
    }

    /// The same rebuild would turn "ready for sex" off on the screen of someone who has it on, without a word from them.
    @Test func aReportedClipLeavesTheStatusAsItWas() async {
        let clips = [clip("a"), clip("b")]
        let (viewModel, _) = makeSUT(
            result: .success(
                PublicUserProfile(
                    handle: "@friend", videoCount: 2, videos: clips, followedByViewer: true, isViewer: false,
                    readyForSex: true)))
        await viewModel.loadIfNeeded()
        #expect(viewModel.profile?.readyForSex == true)

        viewModel.apply([.clip(clips[0].id)])

        #expect(viewModel.clips.map(\.id) == [clips[1].id])
        #expect(viewModel.profile?.readyForSex == true)
    }

    /// And it would take the sex off the screen of someone who has one, without a word from them.
    @Test func applyingAHiddenClipKeepsTheSex() async {
        let clips = [clip("a"), clip("b")]
        let (viewModel, _) = makeSUT(
            result: .success(
                PublicUserProfile(
                    handle: "@friend", videoCount: 2, videos: clips, followedByViewer: true, isViewer: false,
                    sex: .female)))
        await viewModel.loadIfNeeded()
        #expect(viewModel.profile?.sex == .female)

        viewModel.apply([.clip(clips[0].id)])

        #expect(viewModel.clips.map(\.id) == [clips[1].id])
        #expect(viewModel.profile?.sex == .female)
    }

    @Test func effectsThatNameNoClipOfTheGridChangeNothing() async {
        let clips = [clip("a"), clip("b")]
        let profile = PublicUserProfile(handle: "@friend", videoCount: 2, videos: clips)
        let (viewModel, _) = makeSUT(result: .success(profile))
        viewModel.apply([.clip(clips[0].id)])
        #expect(viewModel.profile == nil, "nothing is loaded yet, so nothing is dropped and nothing breaks")

        await viewModel.loadIfNeeded()
        viewModel.apply([.clip(UUID()), .comment(UUID()), .account("@friend")])

        #expect(viewModel.profile == profile)
    }
}

/// Answers public profile loads in order, holding the first one until the test lets it through.
private final class OverlappingProfileRepository: UserProfileRepository, @unchecked Sendable {
    private let answers: [PublicUserProfile]
    private let firstAnswer = ProfileLoadGate()
    private(set) var requests = 0

    init(answers: [PublicUserProfile]) {
        self.answers = answers
    }

    func letTheFirstAnswerThrough() async {
        await firstAnswer.open()
    }

    func fetchPublicProfile(handle: String) async throws -> PublicUserProfile {
        requests += 1
        let call = requests
        if call == 1 { await firstAnswer.wait() }
        return answers[min(call, answers.count) - 1]
    }

    func fetchProfile() async throws -> UserProfile { UserProfile() }
    func updateHandle(_ handle: String) async throws -> String { handle }
    func updateAvatar(imageData: Data, mimeType: String) async throws -> URL {
        URL(string: "https://example.com/a.jpg")!
    }
    func deleteClip(id: UUID) async throws {}
    func setReadyForSex(_ isReady: Bool) async throws -> Bool { isReady }
    func setSex(_ sex: ProfileSex?) async throws -> ProfileSex? { sex }
}

private actor ProfileLoadGate {
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        if isOpen { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func open() {
        isOpen = true
        let pending = waiters
        waiters = []
        pending.forEach { $0.resume() }
    }
}
