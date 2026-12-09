//
//  RenderedPixels.swift
//  Marauders
//

import SwiftUI
import Testing
import UIKit

@testable import Marauders

/// A view drawn to pixels in the dark appearance, so a test can measure what a person would see: which colour a fill
/// is, and how well the darkest or the lightest thing drawn on it reads against it.
@MainActor
struct RenderedPixels {
    struct Pixel: Hashable {
        let red: UInt8
        let green: UInt8
        let blue: UInt8
        let alpha: UInt8
    }

    /// The scale the view is drawn at, so a test can turn pixels back into points.
    static let scale = 3

    let pixels: [Pixel]
    /// The size of the picture in pixels; `pixels` runs along its rows, top to bottom.
    let width: Int
    let height: Int

    /// `content` at 3x, over `background` when it has one.
    init<Content: View>(_ content: Content, over background: Color? = nil) throws {
        let framed =
            content
            .background {
                if let background { background }
            }
            .environment(\.colorScheme, .dark)
        let renderer = ImageRenderer(content: framed)
        renderer.scale = CGFloat(Self.scale)
        let image = try #require(renderer.cgImage, "the view drew nothing")
        let width = image.width
        let height = image.height
        self.width = width
        self.height = height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let colorSpace = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let drew = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard
                let context = CGContext(
                    data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                    bytesPerRow: width * 4, space: colorSpace,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        try #require(drew, "the image could not be read")
        pixels = stride(from: 0, to: bytes.count, by: 4).map {
            Pixel(red: bytes[$0], green: bytes[$0 + 1], blue: bytes[$0 + 2], alpha: bytes[$0 + 3])
        }
    }

    /// The pixels the view drew itself: the corners a capsule leaves, its anti-aliased rim and a shadow are not opaque.
    var opaque: [Pixel] {
        pixels.filter { $0.alpha == 255 }
    }

    /// The pixel in column `x` and row `y`, counted from the top left.
    func pixel(x: Int, y: Int) -> Pixel {
        pixels[y * width + x]
    }

    /// The first and the last column, in points from the left edge, that hold a pixel `isInk` accepts; nil when none does.
    /// `last` is where that column ends, so the two bound the ink.
    func horizontalExtent(where isInk: (Pixel) -> Bool) -> (first: Double, last: Double)? {
        var columns: [Int] = []
        for (index, pixel) in pixels.enumerated() where isInk(pixel) {
            columns.append(index % width)
        }
        guard let first = columns.min(), let last = columns.max() else { return nil }
        return (Double(first) / Double(Self.scale), Double(last + 1) / Double(Self.scale))
    }

    /// The colour most pixels of `among` have: a fill, or the background behind an outline.
    static func commonest(among pixels: [Pixel]) throws -> Pixel {
        let counts = Dictionary(grouping: pixels, by: { $0 }).mapValues(\.count)
        return try #require(counts.max { $0.value < $1.value }?.key, "no pixels")
    }

    /// WCAG relative luminance.
    static func luminance(of pixel: Pixel) -> Double {
        func linear(_ value: UInt8) -> Double {
            let channel = Double(value) / 255
            return channel <= 0.03928 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(pixel.red) + 0.7152 * linear(pixel.green) + 0.0722 * linear(pixel.blue)
    }

    /// WCAG contrast ratio, 1 to 21.
    static func contrast(_ first: Pixel, _ second: Pixel) -> Double {
        let (a, b) = (luminance(of: first), luminance(of: second))
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    /// How well the most readable thing among `pixels` reads against `background`.
    static func strongestContrast(in pixels: [Pixel], against background: Pixel) -> Double {
        pixels.map { contrast($0, background) }.max() ?? 1
    }

    /// Whether `pixel` is `color`, give or take two steps of a channel.
    static func isColor(_ pixel: Pixel, _ color: Color) -> Bool {
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 0
        UIColor(color).getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        return abs(Double(pixel.red) - Double(red) * 255) <= 2
            && abs(Double(pixel.green) - Double(green) * 255) <= 2
            && abs(Double(pixel.blue) - Double(blue) * 255) <= 2
    }

    /// The check every gold fill has to pass: most of what the view drew is the brand gold, and what is drawn on it reads
    /// at 4.5:1. White on this gold would be 2.1:1.
    func expectGoldFillWithReadableContent(sourceLocation: SourceLocation = #_sourceLocation) throws {
        let drawn = opaque
        let fill = try Self.commonest(among: drawn)
        #expect(Self.isColor(fill, .brandGold), "the fill is \(fill)", sourceLocation: sourceLocation)
        let strongest = Self.strongestContrast(in: drawn, against: fill)
        #expect(
            strongest >= 4.5, "what is drawn on the gold reads at \(strongest):1", sourceLocation: sourceLocation)
    }
}
