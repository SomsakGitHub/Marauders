//
//  FeedLikeHeartTests.swift
//  Marauders
//

import SwiftUI
import Testing

@testable import Marauders

/// The heart on the feed's rail is drawn the way Instagram's is: an outline in white until the viewer likes the clip,
/// then a filled one in the brand gold. The state is in the shape and not only in the colour, so a person who cannot tell
/// the two colours apart still sees it (and the like button says "Like" or "Unlike" to VoiceOver).
@MainActor
struct FeedLikeHeartTests {
    /// What the heart drew over black: everything lighter than the background.
    private func ink(of heart: FeedLikeHeart) throws -> [RenderedPixels.Pixel] {
        try RenderedPixels(heart, over: .black).opaque.filter { RenderedPixels.luminance(of: $0) > 0.05 }
    }

    @Test func aHeartNotYetLikedIsWhite() throws {
        let colour = try RenderedPixels.commonest(among: ink(of: FeedLikeHeart(liked: false)))
        #expect(RenderedPixels.isColor(colour, .white), "the heart is \(colour)")
    }

    @Test func aLikedHeartIsGold() throws {
        let colour = try RenderedPixels.commonest(among: ink(of: FeedLikeHeart(liked: true)))
        #expect(RenderedPixels.isColor(colour, .brandGold), "the heart is \(colour)")
    }

    @Test func likingFillsTheHeartAndNotOnlyColoursIt() throws {
        let outline = try ink(of: FeedLikeHeart(liked: false)).count
        let filled = try ink(of: FeedLikeHeart(liked: true)).count
        #expect(
            Double(filled) >= 1.5 * Double(outline), "the liked heart draws \(filled) pixels, the outline \(outline)")
    }
}
