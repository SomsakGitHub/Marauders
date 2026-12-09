//
//  BrandPaletteTests.swift
//  Marauders
//

import SwiftUI
import Testing
import UIKit

@testable import Marauders

/// The app's look is one champagne gold on black. Gold carries text on every dark surface the app draws, the label on a
/// gold fill is dark (white on this gold is 2.1:1), and the asset and the Info.plist key that make the app gold and
/// dark say what the code says.
@MainActor
struct BrandPaletteTests {
    private func channels(of color: UIColor) -> (red: Double, green: Double, blue: Double) {
        let resolved = color.resolvedColor(with: UITraitCollection(userInterfaceStyle: .dark))
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 0
        resolved.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        return (Double(red), Double(green), Double(blue))
    }

    /// WCAG relative luminance of `color` in the dark appearance.
    private func luminance(of color: UIColor) -> Double {
        func linear(_ channel: Double) -> Double {
            channel <= 0.03928 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
        }
        let rgb = channels(of: color)
        return 0.2126 * linear(rgb.red) + 0.7152 * linear(rgb.green) + 0.0722 * linear(rgb.blue)
    }

    private func contrast(_ first: UIColor, _ second: UIColor) -> Double {
        let (a, b) = (luminance(of: first), luminance(of: second))
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    /// Every dark surface a gold text or symbol sits on: the feed, the splash and the map's pins are black, a list's
    /// rows and a sheet's raised cards are the system's dark greys.
    private let darkSurfaces: [(name: String, color: UIColor)] = [
        ("black", .black),
        ("grouped background", .systemGroupedBackground),
        ("row", .secondarySystemGroupedBackground),
        ("raised row", .tertiarySystemGroupedBackground),
    ]

    @Test func goldReachesFourPointFiveToOneOnEveryDarkSurface() {
        for (goldName, gold) in [("gold", Color.brandGold), ("gold highlight", Color.brandGoldHighlight)] {
            for surface in darkSurfaces {
                let ratio = contrast(UIColor(gold), surface.color)
                #expect(ratio >= 4.5, "\(goldName) on \(surface.name) is \(ratio):1")
            }
        }
    }

    @Test func theLabelOnAGoldFillReachesFourPointFiveToOne() {
        for (fillName, fill) in [("gold", Color.brandGold), ("pressed gold", Color.brandGoldDeep)] {
            let ratio = contrast(UIColor(Color.onBrandGold), UIColor(fill))
            #expect(ratio >= 4.5, "the label on \(fillName) is \(ratio):1")
        }
    }

    @Test func theAccentColourAssetIsTheBrandGold() throws {
        let asset = try #require(
            UIColor(named: "AccentColor", in: .main, compatibleWith: UITraitCollection(userInterfaceStyle: .dark)),
            "the AccentColor asset holds no colour")
        let actual = channels(of: asset)
        let expected = channels(of: UIColor(Color.brandGold))
        let tolerance = 1.5 / 255
        #expect(abs(actual.red - expected.red) <= tolerance, "red is \(actual.red), the brand's is \(expected.red)")
        #expect(abs(actual.green - expected.green) <= tolerance, "green is \(actual.green), the brand's is \(expected.green)")
        #expect(abs(actual.blue - expected.blue) <= tolerance, "blue is \(actual.blue), the brand's is \(expected.blue)")
    }

    @Test func theAppIsDarkWhateverTheIPhoneIsSetTo() {
        let style = Bundle.main.object(forInfoDictionaryKey: "UIUserInterfaceStyle") as? String
        #expect(style == "Dark", "UIUserInterfaceStyle is \(style ?? "missing")")
    }
}
