//
//  UserProfile.swift
//  Marauders
//

import Foundation

/// The signed-in user's account summary plus the clips they have uploaded.
struct UserProfile: Equatable, Sendable {
    /// Public handle (always begins with `@`).
    let handle: String
    let country: String?
    /// Public avatar image URL, when set.
    let avatarURL: URL?
    let latitude: Double?
    let longitude: Double?
    let videoCount: Int
    let videos: [FeedVideo]
    /// How many accounts follow the user; nil from a Worker that predates follows.
    let followerCount: Int?
    /// How many accounts the user follows; nil from a Worker that predates follows.
    let followingCount: Int?
    /// Whether the user shows "ready for sex" on their profile; off from a Worker that predates it.
    let readyForSex: Bool
    /// The sex the user shows on their profile; nil when they have none, or from a Worker that predates it.
    let sex: ProfileSex?

    init(
        handle: String = "@marauders",
        country: String? = nil,
        avatarURL: URL? = nil,
        latitude: Double? = nil,
        longitude: Double? = nil,
        videoCount: Int = 0,
        videos: [FeedVideo] = [],
        followerCount: Int? = nil,
        followingCount: Int? = nil,
        readyForSex: Bool = false,
        sex: ProfileSex? = nil
    ) {
        self.handle = handle
        self.country = country
        self.avatarURL = avatarURL
        self.latitude = latitude
        self.longitude = longitude
        self.videoCount = videoCount
        self.videos = videos
        self.followerCount = followerCount
        self.followingCount = followingCount
        self.readyForSex = readyForSex
        self.sex = sex
    }
}
