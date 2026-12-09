//
//  GoldButtonStyleTests.swift
//  Marauders
//

import SwiftUI
import Testing

@testable import Marauders

/// What the gold buttons draw, measured on their pixels: the fill is the brand gold and the label on it can be read.
/// They render the real styles, so a label that goes back to white (2.1:1 on this gold) turns them red.
@MainActor
struct GoldButtonStyleTests {
    @Test func aGoldButtonIsGoldWithALabelThatCanBeRead() throws {
        try RenderedPixels(Button("Try Again") {}.buttonStyle(.gold)).expectGoldFillWithReadableContent()
    }

    @Test func followIsGoldWithALabelThatCanBeRead() throws {
        try RenderedPixels(FollowButton(following: false, minWidth: 140) {}).expectGoldFillWithReadableContent()
    }

    @Test func followingIsReadableOnBlack() throws {
        let drawn = try RenderedPixels(FollowButton(following: true, minWidth: 140) {}, over: .black)
        let background = try RenderedPixels.commonest(among: drawn.pixels)
        #expect(RenderedPixels.isColor(background, .black), "the button is not drawn over black: \(background)")
        let strongest = RenderedPixels.strongestContrast(in: drawn.pixels, against: background)
        #expect(strongest >= 4.5, "the brightest part of the button against black is \(strongest):1")
    }
}
