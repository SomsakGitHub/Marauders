//
//  SplashWordmarkTests.swift
//  Marauders
//

import SwiftUI
import Testing

@testable import Marauders

/// The name under the monogram, drawn to pixels.
@MainActor
struct SplashWordmarkTests {
    /// Letter-spacing adds its space after the last letter too, so the letters alone sit left of the middle of the
    /// frame they are centred in, by half the spacing. The ink, and not the frame, has to be what is centred.
    @Test func theLettersStandInTheMiddleOfTheirFrame() throws {
        let frameWidth = 320.0
        let rendered = try RenderedPixels(SplashWordmark().frame(width: frameWidth, height: 40))
        let ink = try #require(
            rendered.horizontalExtent { $0.alpha > 128 }, "the name drew nothing")
        let middleOfInk = (ink.first + ink.last) / 2
        #expect(
            abs(middleOfInk - frameWidth / 2) <= 1.5,
            "the letters run from \(ink.first) to \(ink.last) pt, their middle is \(middleOfInk) and the frame's is \(frameWidth / 2)"
        )
    }
}
