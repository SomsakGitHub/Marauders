//
//  UITestUserProfileRepository.swift
//  Marauders
//

import Foundation

/// In-memory profile for UI tests — no network. Deletion mutates the store so
/// the grid can be asserted after a delete. Any other handle is someone else's profile, showing the viewer's clips as
/// that person's: they have an owner account, so a player opened from the grid can block it.
final class UITestUserProfileRepository: UserProfileRepository, @unchecked Sendable {
    private var handle = "@marauders"
    private var avatarURL: URL?
    /// The viewer's own "ready for sex" status, off until a UI test turns it on.
    private var readyForSex = false
    /// The viewer's own sex, empty until a UI test picks one.
    private var sex: ProfileSex?
    /// The follows the Follow buttons made, so a profile opened afterwards says the same.
    private let follows: UITestUserFollowRepository?

    /// `includesPhotoPost` puts the photo post of `UITestPhotoFixture`, by the viewer, before the clip.
    init(
        follows: UITestUserFollowRepository? = nil,
        includesPhotoPost: Bool = ProcessInfo.processInfo.arguments.contains("UITEST_PHOTO_POST")
    ) {
        self.follows = follows
        if includesPhotoPost {
            videos.insert(UITestPhotoFixture.post(by: "@marauders"), at: 0)
        }
    }

    private var videos: [FeedVideo] = [
        FeedVideo(
            id: UUID(uuidString: "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE")!,
            streamURL: URL(string: "https://example.com/ui-test-clip.mp4")!,
            latitude: 13.7563,
            longitude: 100.5018,
            country: "TH",
            authorName: "@marauders",
            caption: "UI test clip"
        )
    ]

    func fetchProfile() async throws -> UserProfile {
        UserProfile(
            handle: handle,
            country: "TH",
            avatarURL: avatarURL,
            latitude: 13.7563,
            longitude: 100.5018,
            videoCount: videos.count,
            videos: videos,
            followerCount: 0,
            followingCount: follows?.followedCount ?? 0,
            readyForSex: readyForSex,
            sex: sex
        )
    }

    func fetchPublicProfile(handle: String) async throws -> PublicUserProfile {
        let isViewer = UserHandle.normalized(handle) == UserHandle.normalized(self.handle)
        let following = !isViewer && (follows?.isFollowing(handle) ?? false)
        return PublicUserProfile(
            handle: handle,
            country: "TH",
            avatarURL: avatarURL,
            videoCount: videos.count,
            videos: isViewer ? videos : videos.map { authored(by: handle, followedByViewer: following, clip: $0) },
            followerCount: following ? 1 : 0,
            followingCount: 0,
            followedByViewer: following,
            // Every other account follows the viewer back, so a Follow made here makes Message appear. A profile-only
            // fact: `followingCount` stays 0, and the follow lists (`UITestFollowListRepository`) and the follows
            // (`UITestUserFollowRepository`) still say nobody follows the viewer, as their own comments do.
            followsViewer: !isViewer,
            isViewer: isViewer,
            // The fixture clip's author (@traveler) shows the status and no other account does, so a UI test can read both
            // states on a profile that is not the viewer's. The viewer's own profile says what the viewer chose.
            readyForSex: isViewer ? readyForSex : UserHandle.normalized(handle) == UserHandle.normalized("@traveler"),
            // The same author is Female, as their pin on the Map says (`UITestLocationSharingRepository`); nobody else
            // has a sex, and the viewer's own profile says what the viewer picked.
            sex: isViewer ? sex : (UserHandle.normalized(handle) == UserHandle.normalized("@traveler") ? .female : nil)
        )
    }

    /// `clip` as `handle`'s own clip, the way the Worker answers for another person's profile: someone else's, with the
    /// account that owns it and whether the viewer follows them.
    private func authored(by handle: String, followedByViewer: Bool, clip: FeedVideo) -> FeedVideo {
        FeedVideo(
            id: clip.id,
            streamURL: clip.streamURL,
            latitude: clip.latitude,
            longitude: clip.longitude,
            country: clip.country,
            authorName: handle,
            caption: clip.caption,
            postedByViewer: false,
            authorFollowedByViewer: followedByViewer,
            photoURLs: clip.photoURLs
        )
    }

    func updateHandle(_ handle: String) async throws -> String {
        self.handle = handle
        return handle
    }

    func updateAvatar(imageData: Data, mimeType: String) async throws -> URL {
        let url = URL(string: "https://example.com/ui-test-avatar.\(mimeType == "image/png" ? "png" : "jpg")")!
        avatarURL = url
        return url
    }

    func deleteClip(id: UUID) async throws {
        videos.removeAll { $0.id == id }
    }

    func setReadyForSex(_ isReady: Bool) async throws -> Bool {
        readyForSex = isReady
        return readyForSex
    }

    func setSex(_ sex: ProfileSex?) async throws -> ProfileSex? {
        self.sex = sex
        return self.sex
    }
}
