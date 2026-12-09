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

    /// Following is the quiet state, as on Instagram: a dark grey button with a white label, lighter than the black
    /// behind it and nowhere near the gold of Follow. It is as light as the system's own bordered button beside it on a
    /// profile (Message, 1.8:1 against black), so the two sit in one grey.
    @Test func followingIsGreyWithALabelThatCanBeRead() throws {
        let drawn = try RenderedPixels(FollowButton(following: true, minWidth: 140) {}, over: .black)
        let fill = try RenderedPixels.commonest(among: drawn.pixels)
        #expect(
            abs(Int(fill.red) - Int(fill.green)) <= 4 && abs(Int(fill.green) - Int(fill.blue)) <= 4,
            "the fill of Following is not a grey: \(fill)")
        let black = RenderedPixels.Pixel(red: 0, green: 0, blue: 0, alpha: 255)
        let againstBlack = RenderedPixels.contrast(fill, black)
        #expect(againstBlack >= 1.7, "Following is fainter than a bordered button, its fill is \(againstBlack):1")
        #expect(againstBlack <= 3, "Following is too light, its fill is \(againstBlack):1 against black")
        let strongest = RenderedPixels.strongestContrast(in: drawn.pixels, against: fill)
        #expect(strongest >= 4.5, "the label of Following reads at \(strongest):1 on its grey")
    }

    /// The system's bordered button is a capsule unless it says otherwise (Message on a profile): once it takes the
    /// corners of the gold ones, three points in from its corner is inside the button.
    @Test func aSystemBorderedButtonTakesTheSameCorners() throws {
        let drawn = try RenderedPixels(
            Button("Message") {}.buttonStyle(.bordered).roundedButtonShape(), over: .black)
        let scale = RenderedPixels.scale
        let edge = drawn.pixel(x: 3 * scale, y: drawn.height / 2)
        #expect(edge.red >= 20, "the bordered button draws no fill, its left edge is \(edge)")
        let inside = drawn.pixel(x: 3 * scale, y: 3 * scale)
        #expect(inside.red >= 20, "three points in from the corner is \(inside): a capsule leaves its corners empty")
    }

    /// Instagram's buttons are rounded rectangles of a few points, not capsules: three points in from a corner is
    /// inside the button, and the very corner is still rounded off.
    @Test func aButtonIsARoundedRectangleAndNotACapsule() throws {
        let drawn = try RenderedPixels(Button("Try Again") {}.buttonStyle(.gold))
        let scale = RenderedPixels.scale
        let inside = drawn.pixel(x: 3 * scale, y: 3 * scale)
        #expect(
            inside.alpha == 255 && RenderedPixels.isColor(inside, .brandGold),
            "three points in from the corner is \(inside): a capsule leaves its corners empty")
        let corner = drawn.pixel(x: scale, y: scale)
        #expect(corner.alpha < 255, "one point in from the corner is \(corner): the button is not rounded at all")
    }
}
