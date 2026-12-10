//
//  FeedLikeHeartTests.swift
//  Marauders
//

import SwiftUI
import Testing

@testable import Marauders

/// The like on the feed's rail is a lightning bolt drawn the way Instagram draws its heart: an outline in white until
/// the viewer likes the clip, then a filled one in the brand gold (docs/adr/019-like-bolt.md). The state is in the
/// shape and not only in the colour, so a person who cannot tell the two colours apart still sees it (and the like
/// button says "Like" or "Unlike" to VoiceOver). The type under test keeps the name `FeedLikeHeart` it had with the
/// heart.
@MainActor
struct FeedLikeHeartTests {
    /// What the bolt drew over black: everything lighter than the background.
    private func ink(of icon: FeedLikeHeart) throws -> [RenderedPixels.Pixel] {
        try RenderedPixels(icon, over: .black).opaque.filter { RenderedPixels.luminance(of: $0) > 0.05 }
    }

    @Test func aBoltNotYetLikedIsWhite() throws {
        let colour = try RenderedPixels.commonest(among: ink(of: FeedLikeHeart(liked: false)))
        #expect(RenderedPixels.isColor(colour, .white), "the bolt is \(colour)")
    }

    @Test func aLikedBoltIsGold() throws {
        let colour = try RenderedPixels.commonest(among: ink(of: FeedLikeHeart(liked: true)))
        #expect(RenderedPixels.isColor(colour, .brandGold), "the bolt is \(colour)")
    }

    /// Liking adds at least 10% more ink: the same shape only recoloured adds none. Measured at `RenderedPixels.scale`
    /// (3x) at `.title`: the outline `bolt` draws 1600 pixels and `bolt.fill` 1889 (1.18); `bolt.fill` in both states
    /// draws 1929 white and 1889 gold (0.98), which this fails. At `.title2` a heart drew 1036 and 2768 (2.67) and
    /// `bolt.heart` 1.98, which is why this was once 1.5: a bolt is a thin shape and its fill adds less.
    @Test func likingFillsTheBoltAndNotOnlyColoursIt() throws {
        let outline = try ink(of: FeedLikeHeart(liked: false)).count
        let filled = try ink(of: FeedLikeHeart(liked: true)).count
        #expect(
            Double(filled) >= 1.1 * Double(outline), "the liked bolt draws \(filled) pixels, the outline \(outline)")
    }
}
