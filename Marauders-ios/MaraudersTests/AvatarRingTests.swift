//
//  AvatarRingTests.swift
//  Marauders
//

import SwiftUI
import Testing

@testable import Marauders

/// The ring around an avatar is Instagram's story ring in the app's gold: a ring lit from above, a gap that shows the
/// screen behind it, then the picture. The tests walk in from the edges of the avatar and read the first pixel it fully
/// draws, which is on the ring whatever its width is.
@MainActor
struct AvatarRingTests {
    /// The first fully drawn pixel on the line that starts at (`startX`, `startY`) and steps by (`stepX`, `stepY`).
    private func firstDrawnPixel(
        in drawn: RenderedPixels, startX: Int, startY: Int, stepX: Int, stepY: Int
    ) throws -> RenderedPixels.Pixel {
        var (x, y) = (startX, startY)
        while x >= 0, x < drawn.width, y >= 0, y < drawn.height {
            let pixel = drawn.pixel(x: x, y: y)
            if pixel.alpha == 255 { return pixel }
            x += stepX
            y += stepY
        }
        throw RingNotFound()
    }

    private struct RingNotFound: Error {}

    /// The ring at the top and at the bottom of a 100 pt avatar.
    private func ringTopAndBottom() throws -> (top: RenderedPixels.Pixel, bottom: RenderedPixels.Pixel) {
        let drawn = try RenderedPixels(AvatarView(url: nil, handle: "a", size: 100))
        let top = try firstDrawnPixel(in: drawn, startX: drawn.width / 2, startY: 0, stepX: 0, stepY: 1)
        let bottom = try firstDrawnPixel(
            in: drawn, startX: drawn.width / 2, startY: drawn.height - 1, stepX: 0, stepY: -1)
        return (top, bottom)
    }

    @Test func theRingIsGold() throws {
        let (top, bottom) = try ringTopAndBottom()
        for pixel in [top, bottom] {
            #expect(
                pixel.red > pixel.green && pixel.green > pixel.blue && Int(pixel.red) - Int(pixel.blue) > 50,
                "the ring is not gold: \(pixel)")
        }
    }

    @Test func theRingIsLitFromAbove() throws {
        let (top, bottom) = try ringTopAndBottom()
        let (lighter, darker) = (RenderedPixels.luminance(of: top), RenderedPixels.luminance(of: bottom))
        #expect(lighter > darker + 0.15, "the top of the ring reads \(lighter), the bottom \(darker)")
    }

    @Test func aGapSeparatesTheRingFromThePicture() throws {
        let drawn = try RenderedPixels(AvatarView(url: nil, handle: "a", size: 100))
        // Walking in from the left edge on the middle row: the ring, then nothing, then the avatar.
        let row = drawn.height / 2
        let walk = (0..<drawn.width / 2).map { drawn.pixel(x: $0, y: row).alpha }
        let ring = try #require(walk.firstIndex(of: 255), "no ring on the left edge")
        let gap = try #require(walk[ring...].firstIndex { $0 != 255 }, "the ring runs into the picture")
        let picture = walk[gap...].firstIndex(of: 255)
        #expect(picture != nil, "nothing is drawn inside the ring")
    }
}
