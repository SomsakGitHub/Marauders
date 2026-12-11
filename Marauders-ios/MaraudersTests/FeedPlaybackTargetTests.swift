//
//  FeedPlaybackTargetTests.swift
//  MaraudersTests
//

import Foundation
import Testing

@testable import Marauders

@MainActor
struct FeedPlaybackTargetTests {
    private static func clip(_ n: Int) -> FeedVideo {
        FeedVideo(id: UUID(), streamURL: URL(string: "https://cdn.example.com/clips/\(n).mp4")!)
    }

    private static func photo(_ n: Int) -> FeedVideo {
        let first = URL(string: "https://cdn.example.com/photos/\(n)/01.jpg")!
        let second = URL(string: "https://cdn.example.com/photos/\(n)/02.jpg")!
        return FeedVideo(id: UUID(), streamURL: first, photoURLs: [first, second])
    }

    @Test func aClipIsPlayedWithItsNextAndPreviousClip() {
        let c0 = Self.clip(0)
        let c1 = Self.clip(1)
        let c2 = Self.clip(2)

        #expect(
            FeedPlaybackTarget.target(in: [c0, c1, c2], at: 1)
                == .clip(url: c1.streamURL, neighbors: [c2.streamURL, c0.streamURL]))
    }

    /// The engine is never told a photo URL: a photo post is neither played nor prepared as a neighbour.
    @Test func aPhotoPostIsNeverANeighbourAndGetsNoClipTarget() {
        let c0 = Self.clip(0)
        let p1 = Self.photo(1)
        let c2 = Self.clip(2)
        let p3 = Self.photo(3)
        let videos = [c0, p1, c2, p3]

        #expect(FeedPlaybackTarget.target(in: videos, at: 0) == .clip(url: c0.streamURL, neighbors: []))
        #expect(FeedPlaybackTarget.target(in: videos, at: 1) == .photos(neighbors: [c2.streamURL, c0.streamURL]))
        #expect(FeedPlaybackTarget.target(in: videos, at: 2) == .clip(url: c2.streamURL, neighbors: []))
        #expect(FeedPlaybackTarget.target(in: videos, at: 3) == .photos(neighbors: [c2.streamURL]))
    }

    @Test func twoPhotoPostsInARow() {
        let p0 = Self.photo(0)
        let p1 = Self.photo(1)
        let c2 = Self.clip(2)
        let videos = [p0, p1, c2]

        #expect(FeedPlaybackTarget.target(in: videos, at: 0) == .photos(neighbors: []))
        #expect(FeedPlaybackTarget.target(in: videos, at: 1) == .photos(neighbors: [c2.streamURL]))
    }

    @Test func anIndexOutOfRangeIsClampedAndAnEmptyFeedHasNoTarget() {
        let c0 = Self.clip(0)
        let c1 = Self.clip(1)
        let videos = [c0, c1]

        #expect(FeedPlaybackTarget.target(in: videos, at: 99) == .clip(url: c1.streamURL, neighbors: [c0.streamURL]))
        #expect(FeedPlaybackTarget.target(in: videos, at: -1) == .clip(url: c0.streamURL, neighbors: [c1.streamURL]))
        #expect(FeedPlaybackTarget.target(in: [], at: 0) == nil)
    }

    @Test func onlyVideoPostsAmongTheFirstThreeAreWarmed() {
        let p = Self.photo(0)
        let c1 = Self.clip(1)
        let c2 = Self.clip(2)
        let c3 = Self.clip(3)

        #expect(FeedPlaybackTarget.warmableURLs(in: [p, c1, c2, c3]) == [c1.streamURL, c2.streamURL])
    }
}
