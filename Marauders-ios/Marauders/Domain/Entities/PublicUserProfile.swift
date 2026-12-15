//
//  PublicUserProfile.swift
//  Marauders
//

import Foundation

/// Another user's public profile, viewable without signing in.
struct PublicUserProfile: Equatable, Sendable {
    /// Public handle (always begins with `@`).
    let handle: String
    let country: String?
    /// Public avatar image URL, when set.
    let avatarURL: URL?
    let videoCount: Int
    let videos: [FeedVideo]
    /// How many accounts follow this one; nil from a Worker that predates follows.
    let followerCount: Int?
    /// How many accounts this one follows; nil from a Worker that predates follows.
    let followingCount: Int?
    /// Whether the viewer who asked follows this account; false for a guest, nil where the Worker predates follows.
    let followedByViewer: Bool?
    /// Whether this account follows the viewer back; false for a guest, nil where the Worker predates the field.
    let followsViewer: Bool?
    /// Whether the profile is the viewer's own; nil where the Worker predates follows.
    let isViewer: Bool?
    /// Whether the account shows "ready for sex" on its profile; off from a Worker that predates it.
    let readyForSex: Bool
    /// The sex the account shows on its profile; nil when it has none, or from a Worker that predates it.
    let sex: ProfileSex?

    init(
        handle: String,
        country: String? = nil,
        avatarURL: URL? = nil,
        videoCount: Int = 0,
        videos: [FeedVideo] = [],
        followerCount: Int? = nil,
        followingCount: Int? = nil,
        followedByViewer: Bool? = nil,
        followsViewer: Bool? = nil,
        isViewer: Bool? = nil,
        readyForSex: Bool = false,
        sex: ProfileSex? = nil
    ) {
        self.handle = handle
        self.country = country
        self.avatarURL = avatarURL
        self.videoCount = videoCount
        self.videos = videos
        self.followerCount = followerCount
        self.followingCount = followingCount
        self.followedByViewer = followedByViewer
        self.followsViewer = followsViewer
        self.isViewer = isViewer
        self.readyForSex = readyForSex
        self.sex = sex
    }
}
